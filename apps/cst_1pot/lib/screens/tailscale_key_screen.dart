import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../link_trace.dart';
import '../phone_text_scale.dart';
import '../widgets/cst_settings_list.dart';
import '../tailscale_remote_provision.dart';

/// What the in-app Tailscale screen is for.
enum TailscaleKeyMode {
  /// Sign in, auto-generate a one-time auth key and capture it.
  key,

  /// Machines page: turn off key expiry for the grill.
  expiry,
}

/// Full-screen Tailscale admin console in a web view with a fixed instruction
/// panel. In [TailscaleKeyMode.key] it pops with the captured `tskey-auth-…`.
class TailscaleKeyScreen extends StatefulWidget {
  const TailscaleKeyScreen({
    super.key,
    this.mode = TailscaleKeyMode.key,
    this.deviceLabel = 'grill',
    this.expiryNeedles = const <String>[],
    this.mockAsset,
    this.googleInWebView = false,
    this.automate = true,
  });

  /// Test only: let Google sign-in run inside the web view (Safari user agent)
  /// so the automation can be exercised on the real console with a Google account.
  final bool googleInWebView;

  /// Test only: plain console browsing (no auto-click), e.g. to revoke test keys.
  final bool automate;

  final TailscaleKeyMode mode;

  /// 'grill' or 'phone': used in the instructions and key description.
  final String deviceLabel;

  /// Text that identifies the grill row on the machines page (tailnet IP, host).
  final List<String> expiryNeedles;

  /// Test only: load this bundled page instead of login.tailscale.com.
  final String? mockAsset;

  static const keysUrl = 'https://login.tailscale.com/admin/settings/keys';
  static const machinesUrl = 'https://login.tailscale.com/admin/machines';

  @override
  State<TailscaleKeyScreen> createState() => _TailscaleKeyScreenState();
}

enum _Stage { loading, signIn, google, welcome, keys, captured, machines, expiryDone, error }

class _TailscaleKeyScreenState extends State<TailscaleKeyScreen> {
  late final WebViewController _web;
  bool _collapsed = false;
  Timer? _tick;
  String _script = '';
  _Stage _stage = _Stage.loading;
  String _detail = '';
  String _url = '';
  String? _key;
  String _lastStepLog = '';
  bool _googleOnPage = false;
  Timer? _finish;

  bool get _isKeyMode => widget.mode == TailscaleKeyMode.key;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setUserAgent(widget.googleInWebView
          ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 '
              '(KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1'
          : null)
      ..addJavaScriptChannel('CST', onMessageReceived: (m) => _onJs(m.message))
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigation,
          onPageStarted: (url) => _setUrl(url),
          onPageFinished: (url) {
            _setUrl(url);
            unawaited(_inject());
            if (widget.mockAsset != null && !_isKeyMode) {
              unawaited(_web.runJavaScript("go('machines')"));
            }
          },
          onUrlChange: (c) => _setUrl(c.url ?? _url),
          onWebResourceError: (e) {
            // 102 = load cancelled by our own navigation policy (Google intercept).
            if (e.isForMainFrame == true && e.errorCode != 102 && _stage != _Stage.google) {
              _log('page error ${e.errorCode} ${e.description}');
              setState(() {
                _stage = _Stage.error;
                _detail = e.description;
              });
            }
          },
        ),
      );
    unawaited(_start());
  }

  Future<void> _start() async {
    _script = await rootBundle.loadString('assets/tailscale_key/automation.js');
    _log('open ${widget.mode.name} for ${widget.deviceLabel}${widget.mockAsset != null ? ' (mock)' : ''}');
    final mock = widget.mockAsset;
    if (mock != null) {
      await _web.loadFlutterAsset(mock);
    } else {
      await _web.loadRequest(Uri.parse(
        _isKeyMode ? TailscaleKeyScreen.keysUrl : TailscaleKeyScreen.machinesUrl,
      ));
    }
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _pump());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _finish?.cancel();
    super.dispose();
  }

  void _log(String msg) => LinkTrace.instance.tskey(msg);

  void _setUrl(String url) {
    if (url.isEmpty || url == _url) return;
    _url = url;
    final u = Uri.tryParse(url);
    _log('url ${u == null ? url : '${u.host}${u.path}'}');
    if (_stage == _Stage.loading || _stage == _Stage.error) {
      setState(() => _stage = _Stage.loading);
    }
  }

  NavigationDecision _onNavigation(NavigationRequest req) {
    final u = Uri.tryParse(req.url);
    final host = u?.host ?? '';
    if (!widget.googleInWebView &&
        (host == 'accounts.google.com' || host.endsWith('.accounts.google.com'))) {
      _log('Google sign-in blocked in app web view -> showing Safari option');
      setState(() => _stage = _Stage.google);
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  Future<void> _inject() async {
    if (_script.isEmpty) return;
    try {
      await _web.runJavaScript(_script);
    } catch (_) {}
  }

  Future<void> _pump() async {
    if (!mounted || _script.isEmpty || !widget.automate) return;
    if (_stage == _Stage.google || _stage == _Stage.expiryDone) return;
    if (_stage == _Stage.captured && _isKeyMode) return;
    final cfg = jsonEncode({
      'mode': _isKeyMode ? 'key' : 'expiry',
      'description': 'Chain Smoker ${widget.deviceLabel}',
      'closeAfterKey': false,
      'needles': widget.expiryNeedles,
    });
    try {
      await _web.runJavaScript('$_script\n;window.__cstTick && window.__cstTick($cfg);');
    } catch (_) {}
  }

  void _onJs(String raw) {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'page':
        final g = m['google'] == true;
        if (g != _googleOnPage) setState(() => _googleOnPage = g);
        _onPageKind('${m['kind']}');
        break;
      case 'step':
        final s = '${m['s']}';
        if (s != _lastStepLog) {
          _lastStepLog = s;
          _log('step: $s');
          setState(() => _detail = s);
        }
        break;
      case 'key':
        final k = TailscaleRemoteProvision.normalizeAuthKey('${m['key']}');
        if (TailscaleRemoteProvision.isAuthKey(k) && k != _key) {
          _log('key captured ${TailscaleRemoteProvision.maskAuthKey(k)}');
          _keyReady(k, pasted: false);
        }
        break;
      case 'expiry':
        _log('grill key expiry disabled');
        setState(() => _stage = _Stage.expiryDone);
        break;
    }
  }

  void _onPageKind(String kind) {
    if (_stage == _Stage.google || _stage == _Stage.captured || _stage == _Stage.expiryDone) {
      return;
    }
    final next = switch (kind) {
      'login' || 'idp' => _Stage.signIn,
      'keys' => _isKeyMode ? _Stage.keys : _Stage.welcome,
      'machines' => _isKeyMode ? _Stage.welcome : _Stage.machines,
      'welcome' || 'admin' || 'other' => _Stage.welcome,
      _ => _stage,
    };
    if (next != _stage) {
      _log('stage ${next.name} (page $kind)');
      setState(() => _stage = next);
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    final m = RegExp(r'tskey-auth-[A-Za-z0-9_-]+').firstMatch(text);
    final k = TailscaleRemoteProvision.normalizeAuthKey(m?.group(0) ?? text);
    if (!TailscaleRemoteProvision.isAuthKey(k)) {
      _log('paste: clipboard has no tskey-auth key');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No Tailscale key (tskey-auth-…) on the clipboard.')),
      );
      return;
    }
    _log('key pasted ${TailscaleRemoteProvision.maskAuthKey(k)}');
    _keyReady(k, pasted: true);
  }

  /// Key in hand: close Tailscale's own "Generated new key" dialog, flash a
  /// success state, then hand the key back automatically. No Use/Cancel step.
  void _keyReady(String k, {required bool pasted}) {
    HapticFeedback.mediumImpact();
    setState(() {
      _key = k;
      _stage = _Stage.captured;
      _collapsed = false;
    });
    if (!pasted) {
      unawaited(_closeKeyDialog());
      Timer(const Duration(milliseconds: 600), () => unawaited(_closeKeyDialog()));
    }
    _finish?.cancel();
    _finish = Timer(const Duration(milliseconds: 1300), () {
      if (!mounted || _stage != _Stage.captured || _key == null) return;
      _log('auto-continue: key handed to ${widget.deviceLabel} setup');
      Navigator.of(context).pop(_key);
    });
  }

  Future<void> _closeKeyDialog() async {
    if (_script.isEmpty) return;
    try {
      await _web.runJavaScript('$_script\n;window.__cstCloseKeyDialog && window.__cstCloseKeyDialog();');
    } catch (_) {}
  }

  Future<void> _openInSafari() async {
    _log('Google: opening Keys page in Safari sheet');
    final ok = await launchUrl(
      Uri.parse(_isKeyMode ? TailscaleKeyScreen.keysUrl : TailscaleKeyScreen.machinesUrl),
      mode: LaunchMode.inAppBrowserView,
    );
    if (!ok) {
      await launchUrl(Uri.parse(TailscaleKeyScreen.keysUrl), mode: LaunchMode.externalApplication);
    }
  }

  void _backToSignIn() {
    setState(() => _stage = _Stage.signIn);
    unawaited(_web.canGoBack().then((b) => b ? null : _web.reload()));
  }

  Future<void> _goTo(String url) async {
    if (widget.mockAsset != null) {
      final page = url.contains('machines') ? 'machines' : 'keys';
      await _web.runJavaScript("go('$page')");
      return;
    }
    await _web.loadRequest(Uri.parse(url));
  }

  // ---------------------------------------------------------------- UI

  /// Short copy for the instruction strip: one-line title, at most ~2 lines body.
  ({String title, String body}) get _copy {
    final dev = widget.deviceLabel;
    if (!widget.automate) return (title: 'Tailscale console (test, no auto-click)', body: '');
    switch (_stage) {
      case _Stage.loading:
        return (title: 'Opening Tailscale…', body: '');
      case _Stage.signIn:
        return (
          title: _isKeyMode ? 'Step 1 of 2 · Sign in to Tailscale' : 'Sign in to Tailscale',
          body: _googleOnPage && !widget.googleInWebView
              ? 'Use any sign-in above. Google opens in Safari.'
              : 'Use any sign-in above. It\'s free.',
        );
      case _Stage.google:
        return _isKeyMode
            ? (
                title: 'Google sign-in opens in Safari',
                body: 'Sign in, tap Generate auth key… → Generate key → Copy, close Safari, then Paste key.',
              )
            : (
                title: 'Google sign-in opens in Safari',
                body: 'Sign in, tap ⋯ on your grill → Disable key expiry, then close Safari.',
              );
      case _Stage.welcome:
        return (
          title: _isKeyMode ? 'Step 1 of 2 · Finish Tailscale setup' : 'Opening your machines…',
          body: _isKeyMode ? 'Skip "add a device", then tap Go to Keys.' : '',
        );
      case _Stage.keys:
        return (title: 'Step 2 of 2 · Creating your $dev key…', body: 'Hands off for a few seconds.');
      case _Stage.captured:
        return (
          title: 'Success — $dev key saved',
          body: 'Continuing… (${TailscaleRemoteProvision.maskAuthKey(_key ?? '')})',
        );
      case _Stage.machines:
        return (
          title: 'Turning off key expiry for your grill…',
          body: _detail.isEmpty ? '' : 'If it stalls: ⋯ on the grill row → Disable key expiry.',
        );
      case _Stage.expiryDone:
        return (title: 'Key expiry is off for your grill', body: 'Your grill stays connected.');
      case _Stage.error:
        return (title: 'Couldn\'t load Tailscale', body: _detail);
    }
  }

  static const _blue = Color(0xFF0A84FF);
  static const _secondary = Color(0xFF98989F);

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // Read the raw view: an enclosing Scaffold may already have consumed the
    // keyboard inset from MediaQuery.
    final keyboardUp = mq.viewInsets.bottom > 0 || View.of(context).viewInsets.bottom > 0;
    final page = _isKeyMode ? 'Tailscale key' : 'Controller key expiry';
    final path = [
      'Settings',
      'Connection',
      'Away from home',
      page,
    ];
    return MediaQuery(
      data: PhoneTextScale.apply(mq),
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: true,
        body: Column(
          children: [
            ColoredBox(
              color: Colors.black,
              child: Row(
                children: [
                  Expanded(
                    child: GxPathBar(
                      path: GxSettingsScaffold.pathForBar(path),
                      canPop: true,
                      onBack: () => Navigator.of(context).maybePop(),
                      onCrumb: (barIndex) {
                        final full = GxSettingsScaffold.withSettingsRoot(path);
                        GxSettingsScaffold.popToCrumb(
                          context,
                          full,
                          GxSettingsScaffold.barIndexToFullIndex(
                            full,
                            barIndex,
                          ),
                        );
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: 'Reload',
                    icon: const Icon(Icons.refresh, size: 22, color: _blue),
                    onPressed: () => _web.reload(),
                  ),
                ],
              ),
            ),
            Expanded(child: WebViewWidget(controller: _web)),
            if (!keyboardUp) _strip(context),
          ],
        ),
      ),
    );
  }

  Widget _strip(BuildContext context) {
    final c = _copy;
    final done = _stage == _Stage.captured || _stage == _Stage.expiryDone;
    final busy = widget.automate && (_stage == _Stage.keys || _stage == _Stage.loading || _stage == _Stage.machines);
    final actions = _actions();
    final showBody = !_collapsed && c.body.isNotEmpty;
    return Material(
      color: const Color(0xFF1C1C1E),
      child: SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0xFF38383A), width: 0.5)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => setState(() => _collapsed = !_collapsed),
                child: Row(
                  children: [
                    if (done)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Icon(Icons.check_circle, color: Color(0xFF30D158), size: 18),
                      )
                    else if (busy)
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: _secondary),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        c.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      height: 28,
                      child: Icon(
                        _collapsed ? Icons.expand_less : Icons.expand_more,
                        color: _secondary,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
              if (showBody)
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 12),
                  child: Text(
                    c.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _secondary, fontSize: 13, height: 1.3),
                  ),
                ),
              if (!_collapsed && actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 12),
                  child: Wrap(spacing: 8, runSpacing: 6, children: actions),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _actions() {
    Widget filled(String label, VoidCallback onTap) => SizedBox(
          height: 32,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _blue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            onPressed: onTap,
            child: Text(label),
          ),
        );
    Widget plain(String label, VoidCallback onTap) => SizedBox(
          height: 32,
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: _blue,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: const TextStyle(fontSize: 15),
            ),
            onPressed: onTap,
            child: Text(label),
          ),
        );
    switch (_stage) {
      case _Stage.google:
        return [
          filled('Open in Safari', _openInSafari),
          if (_isKeyMode) plain('Paste key', _pasteFromClipboard),
          plain('Other sign-in', _backToSignIn),
        ];
      case _Stage.captured:
        return const <Widget>[];
      case _Stage.expiryDone:
        return [filled('Done', () => Navigator.of(context).pop('expiry-disabled'))];
      case _Stage.welcome:
        return [
          filled(_isKeyMode ? 'Go to Keys' : 'Go to Machines',
              () => _goTo(_isKeyMode ? TailscaleKeyScreen.keysUrl : TailscaleKeyScreen.machinesUrl)),
          if (_isKeyMode) plain('Paste key', _pasteFromClipboard),
        ];
      case _Stage.error:
        return [
          filled('Try again', () => _web.reload()),
          if (_isKeyMode) plain('Paste key', _pasteFromClipboard),
        ];
      case _Stage.signIn:
        return _isKeyMode ? [plain('Have a key? Paste it', _pasteFromClipboard)] : const <Widget>[];
      default:
        return const <Widget>[];
    }
  }
}
