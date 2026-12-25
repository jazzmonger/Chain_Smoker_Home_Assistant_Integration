import 'live_probes.dart';

/// One user-defined Steinhart-Hart curve. An empty name means the slot is unused.
class MeatProbeCurve {
  const MeatProbeCurve({this.name = '', this.a = 0, this.b = 0, this.c = 0});

  final String name;
  final double a;
  final double b;
  final double c;

  bool get used => name.trim().isNotEmpty;
}

const kEmptyMeatProbeCurves = <MeatProbeCurve>[
  MeatProbeCurve(),
  MeatProbeCurve(),
  MeatProbeCurve(),
  MeatProbeCurve(),
];

class DeviceState {
  const DeviceState({
    this.go = false,
    this.cookMode = 'Heat',
    this.pLevel = 'P0',
    this.setpointF = 225,
    this.chamberF,
    this.firepotF,
    this.pelletPct,
    this.pelletDistanceMm,
    this.statusMsg = '',
    this.connected = false,
    this.linkLabel = 'Not connected',
    this.augerOn = false,
    this.hotrodOn = false,
    this.fanOn = false,
    this.manualAugerHold = false,
    this.manualHotrodHold = false,
    this.primeActive = false,
    this.doorMode = false,
    this.doorLeftS = 0,
    this.cookRunS = 0,
    this.totalRunS = 0,
    this.wifiIp = '',
    this.wifiSsid = '',
    this.grillWifiStaUp,
    this.lanHostname = '',
    this.firmwareVersion = '',
    this.commsFw = '',
    this.fwTarget = '',
    this.fwInstallComms = '',
    this.fwInstallCore = '',
    this.fwCatComms = '',
    this.fwCatCore = '',
    this.fwCatChannel = '',
    this.fwCatOk = false,
    this.fwCatSeq = 0,
    this.hwRevision = '',
    this.rtdStatus = '',
    this.rtdLastFault = '',
    this.smokerDisplayName = '',
    this.fwProgress = -1,
    this.fwUpdateNote = '',
    this.unitsFahrenheit = true,
    this.themeDark = true,
    this.brightnessPct = 100,
    this.backlightSleepMin = 60,
    this.tzId = '',
    this.relightF = 293,
    this.chamberCalOffsetF = 0,
    this.firepotTc = false,
    this.firepotSensorError = false,
    this.resumePowerLoss = true,
    this.resumeMaxS = 300,
    this.cookDiag = false,
    this.recipeWaiting = false,
    this.recipeWaitingName = '',
    this.recipeId = '',
    this.recipeLoadErr = '',
    this.recipeLoadErrId = '',
    this.recipeStatus = '',
    this.recipeStep = 0,
    this.recipeStepCount = 0,
    this.recipeRemainingS = -1,
    this.recipeWaitTemp = false,
    this.recipeSuspended = false,
    this.recipeAwaitUser = false,
    this.recipeChoice = '',
    this.recipeChoiceN = 0,
    this.recipeSkipMask = 0,
    this.recipeRunId = 0,
    this.meatProbeOn = const [false, false, false, false],
    this.meatProbeCalF = const [0, 0, 0, 0],
    this.meatProbeProfile = const [0, 0, 0, 0],
    this.meatProbeCurves = kEmptyMeatProbeCurves,
    this.meatCalNames = const ['Custom 1', 'Custom 2'],
    this.meatCalUsed = const [false, false],
    this.pelletWarnPct = 20,
    this.pelletCalEmptyMm = 200,
    this.pelletCalFullMm = 50,
    this.pelletTofEnabled = false,
    this.pelletSensorInstalled,
    this.childproofLockEnabled = false,
    this.childproofIdleMin = 5,
    this.settingsApiAvailable = false,
    this.cloudConnected = false,
    this.haApiLinked = false,
    this.bleClientLinked = false,
    this.phoneLanLinked = false,
    this.tailnetLinked = false,
    this.phoneTunnelUp = false,
    this.waitingSmokerAck = false,
    this.mqttBrokerHost = '',
    this.bleLinkUp = false,
    this.lanLinkUp = false,
    this.vpnLinkUp = false,
    this.portalCloudVisible = false,
    this.portalCloudUp = false,
    this.activePath = '',
    this.activeTarget = '',
    this.pathHandover = false,
    this.grillBlePaired,
    this.grillBlePairingReady = false,
    this.grillDataLive = false,
    this.cloudViewLive = false,
    this.probesCloud = const ProbesCloudMqtt(),
    this.probesLocal = const ProbesLocalMqtt(),
  });

  final bool go;
  final String cookMode;
  final String pLevel;
  final double setpointF;
  final double? chamberF;
  final double? firepotF;
  final double? pelletPct;
  final double? pelletDistanceMm;
  final String statusMsg;
  final bool connected;
  final String linkLabel;
  /// Live auger / hotrod GPIO (graph, auger strip).
  final bool augerOn;
  final bool hotrodOn;
  final bool fanOn;
  /// User manual hold (home Auger / Hotrod pills).
  final bool manualAugerHold;
  final bool manualHotrodHold;
  final bool primeActive;
  final bool doorMode;
  final int doorLeftS;

  /// Seconds this cook has been on. 0 while Off.
  final int cookRunS;

  /// Finished cook time stored on the controller. The current cook is added
  /// when it ends.
  final int totalRunS;

  final String wifiIp;
  final String wifiSsid;
  /// null until live MQTT reports; false when grill STA is down.
  final bool? grillWifiStaUp;
  final String lanHostname;
  final String firmwareVersion;
  /// Communications (C5/C6) version from cst/live.
  final String commsFw;
  /// Image currently being installed: core or comms. Empty when idle.
  final String fwTarget;
  /// Catalog target Communications version during an active OTA (from cst/live).
  final String fwInstallComms;
  /// Catalog target Core version during an active OTA (from cst/live).
  final String fwInstallCore;
  /// Latest Communications from the grill VPS catalog fetch (cst/live).
  final String fwCatComms;
  /// Latest Core from the grill VPS catalog fetch (cst/live).
  final String fwCatCore;
  /// Catalog channel from the controller: stable or development. Empty until a check.
  final String fwCatChannel;
  final bool fwCatOk;
  final int fwCatSeq;
  /// Board hardware revision, for example 0.0.1b.
  final String hwRevision;
  /// MAX31865 register 0x07 this sample: Normal or Fault.
  final String rtdStatus;
  /// Last chamber RTD fault cause stored on the controller.
  final String rtdLastFault;
  /// Friendly label stored on the controller (NVS).
  final String smokerDisplayName;
  /// Grill download percent. -1 when idle.
  final int fwProgress;
  /// Panel firmware update status (from controller live MQTT).
  final String fwUpdateNote;
  final bool unitsFahrenheit;
  final bool themeDark;
  final double brightnessPct;
  final int backlightSleepMin;
  final String tzId;
  final double relightF;
  final double chamberCalOffsetF;
  /// Cook Settings. Off: hide the Control firepot line and use the timed light.
  final bool firepotTc;
  /// Firepot probe missed for 60 s. The switch is off and Control shows the error line.
  final bool firepotSensorError;
  /// Cook Settings. Resume a cook after a power loss (needs the firepot sensor).
  final bool resumePowerLoss;
  /// Longest power loss, in seconds, a cook resumes after.
  final int resumeMaxS;
  /// Beta test. Cook Diagnostics switch on the controller.
  final bool cookDiag;
  /// A recipe from the Online portal is loaded and waits for Start.
  final bool recipeWaiting;
  final String recipeWaitingName;
  /// The recipe loaded on the controller. Status is waiting, running, done,
  /// cancelled, or empty when none is loaded.
  final String recipeId;

  /// Why the controller could not load a recipe, and which one. Empty when none.
  final String recipeLoadErr;
  final String recipeLoadErrId;
  final String recipeStatus;
  /// Active step, 0-based. Steps below it are complete.
  final int recipeStep;
  final int recipeStepCount;
  /// Seconds left in a timed active step. -1 when the step has no timer.
  final int recipeRemainingS;

  /// The step is on, and the clock waits until the chamber is within 5 F.
  final bool recipeWaitTemp;

  /// The step clock is held. Heat or Smoke stays on until Resume or Cancel.
  final bool recipeSuspended;

  /// A Notify or wait-for-temperature step is done and waiting for Continue.
  final bool recipeAwaitUser;

  /// Last Skip or Continue the controller reported. Empty when none.
  final String recipeChoice;

  /// Increments each time Skip or Continue is chosen, on either side.
  final int recipeChoiceN;

  /// Bit N is set when step N will be skipped as soon as the cook reaches it.
  final int recipeSkipMask;

  /// Monotonic run id for recipe notify alert ids (`<run>-<step>`).
  final int recipeRunId;
  final List<bool> meatProbeOn;
  final List<double> meatProbeCalF;

  /// Per jack: 0 Generic Curved Probe, 1 ET-73 HM, 2 ET-73 SP, 3 ThermoWorks, 4 iGrill,
  /// 5 Custom 1, 6 Custom 2, 7-10 typed curves.
  final List<int> meatProbeProfile;
  final List<MeatProbeCurve> meatProbeCurves;
  final List<String> meatCalNames;
  final List<bool> meatCalUsed;
  final double pelletWarnPct;
  final double pelletCalEmptyMm;
  final double pelletCalFullMm;
  final bool pelletTofEnabled;

  /// Hardware hopper ToF present, when the grill reported a flag.
  final bool? pelletSensorInstalled;
  final bool childproofLockEnabled;
  /// Minutes with no panel touch before childproof lock. 1..30.
  final int childproofIdleMin;
  final bool settingsApiAvailable;
  final bool cloudConnected;
  final bool haApiLinked;
  final bool bleClientLinked;
  final bool phoneLanLinked;
  final bool tailnetLinked;

  /// In-app tailnet node is up, even while cook traffic is still on home Wi-Fi.
  final bool phoneTunnelUp;

  /// True while a phone command is awaiting confirmation from the controller.
  final bool waitingSmokerAck;

  /// Active LAN MQTT broker (monolithic; LAN IPv4 or tailnet 100.x). Drives the home link badge.
  final String mqttBrokerHost;

  /// Per-link availability for the home link rail (grey when up, hidden when not).
  /// BLE: GATT session to the grill is open.
  final bool bleLinkUp;

  /// Home LAN: phone on Wi-Fi and the grill broker answers on its LAN address.
  final bool lanLinkUp;

  /// VPN: in-app tailnet node up (or LAN MQTT live over the tailnet).
  final bool vpnLinkUp;

  /// Online portal account saved on this phone (show cloud icon).
  final bool portalCloudVisible;

  /// Phone VPS session is up (CONNACK). The controller's cloud link does not set this.
  final bool portalCloudUp;

  /// Link carrying cook data now: '' (none), 'ble', 'lan', 'vpn'. Drawn yellow.
  final String activePath;

  /// Address used by the active path (LAN IPv4, tailnet 100.x, or BLE name).
  final String activeTarget;

  /// Planned path change in progress (e.g. Wi-Fi -> cellular). UI keeps the
  /// cook screen as-is and does not show the reconnect banner.
  final bool pathHandover;

  /// null until BLE status reports pairing; false after factory reset on grill.
  final bool? grillBlePaired;

  /// Grill is advertising and awaiting phone setup (Ready for BT Pairing).
  final bool grillBlePairingReady;

  /// True only while cook telemetry is fresh from the active Wi-Fi/BLE/VPN path.
  final bool grillDataLive;

  /// No Wi-Fi, Bluetooth, or VPN path to the controller, and the VPS reader is
  /// receiving its cook telemetry now. View only: no cook commands.
  final bool cloudViewLive;

  final ProbesCloudMqtt probesCloud;
  final ProbesLocalMqtt probesLocal;

  bool get thermoworksLinked => probesCloud.thermoworksLinked;
  bool get localMeatProbesAvailable => probesLocal.probes.isNotEmpty;

  static const empty = DeviceState();

  DeviceState copyWith({
    bool? go,
    String? cookMode,
    String? pLevel,
    double? setpointF,
    double? chamberF,
    double? firepotF,
    bool applyChamberF = false,
    bool applyFirepotF = false,
    bool applyPelletReading = false,
    double? pelletPct,
    double? pelletDistanceMm,
    String? statusMsg,
    bool? connected,
    String? linkLabel,
    bool? augerOn,
    bool? hotrodOn,
    bool? fanOn,
    bool? manualAugerHold,
    bool? manualHotrodHold,
    bool? primeActive,
    bool? doorMode,
    int? doorLeftS,
    int? cookRunS,
    int? totalRunS,
    String? wifiIp,
    String? wifiSsid,
    bool? grillWifiStaUp,
    String? lanHostname,
    String? firmwareVersion,
    String? commsFw,
    String? fwTarget,
    String? fwInstallComms,
    String? fwInstallCore,
    String? fwCatComms,
    String? fwCatCore,
    String? fwCatChannel,
    bool? fwCatOk,
    int? fwCatSeq,
    String? hwRevision,
    String? rtdStatus,
    String? rtdLastFault,
    String? smokerDisplayName,
    int? fwProgress,
    String? fwUpdateNote,
    bool? unitsFahrenheit,
    bool? themeDark,
    double? brightnessPct,
    int? backlightSleepMin,
    String? tzId,
    double? relightF,
    double? chamberCalOffsetF,
    bool? firepotTc,
    bool? firepotSensorError,
    bool? resumePowerLoss,
    int? resumeMaxS,
    bool? cookDiag,
    bool? recipeWaiting,
    String? recipeWaitingName,
    String? recipeId,
    String? recipeLoadErr,
    String? recipeLoadErrId,
    String? recipeStatus,
    int? recipeStep,
    int? recipeStepCount,
    int? recipeRemainingS,
    bool? recipeWaitTemp,
    bool? recipeSuspended,
    bool? recipeAwaitUser,
    String? recipeChoice,
    int? recipeChoiceN,
    int? recipeSkipMask,
    int? recipeRunId,
    List<bool>? meatProbeOn,
    List<double>? meatProbeCalF,
    List<int>? meatProbeProfile,
    List<MeatProbeCurve>? meatProbeCurves,
    List<String>? meatCalNames,
    List<bool>? meatCalUsed,
    double? pelletWarnPct,
    double? pelletCalEmptyMm,
    double? pelletCalFullMm,
    bool? pelletTofEnabled,
    bool? pelletSensorInstalled,
    bool? childproofLockEnabled,
    int? childproofIdleMin,
    bool? settingsApiAvailable,
    bool? cloudConnected,
    bool? haApiLinked,
    bool? bleClientLinked,
    bool? phoneLanLinked,
    bool? tailnetLinked,
    bool? phoneTunnelUp,
    bool? waitingSmokerAck,
    String? mqttBrokerHost,
    bool? bleLinkUp,
    bool? lanLinkUp,
    bool? vpnLinkUp,
    bool? portalCloudVisible,
    bool? portalCloudUp,
    String? activePath,
    String? activeTarget,
    bool? pathHandover,
    bool? grillBlePaired,
    bool? grillBlePairingReady,
    bool? grillDataLive,
    bool? cloudViewLive,
    ProbesCloudMqtt? probesCloud,
    ProbesLocalMqtt? probesLocal,
  }) {
    return DeviceState(
      go: go ?? this.go,
      cookMode: cookMode ?? this.cookMode,
      pLevel: pLevel ?? this.pLevel,
      setpointF: setpointF ?? this.setpointF,
      chamberF: applyChamberF ? chamberF : (chamberF ?? this.chamberF),
      firepotF: applyFirepotF ? firepotF : (firepotF ?? this.firepotF),
      pelletPct: applyPelletReading ? pelletPct : (pelletPct ?? this.pelletPct),
      pelletDistanceMm: applyPelletReading
          ? pelletDistanceMm
          : (pelletDistanceMm ?? this.pelletDistanceMm),
      statusMsg: statusMsg ?? this.statusMsg,
      connected: connected ?? this.connected,
      linkLabel: linkLabel ?? this.linkLabel,
      augerOn: augerOn ?? this.augerOn,
      hotrodOn: hotrodOn ?? this.hotrodOn,
      fanOn: fanOn ?? this.fanOn,
      manualAugerHold: manualAugerHold ?? this.manualAugerHold,
      manualHotrodHold: manualHotrodHold ?? this.manualHotrodHold,
      primeActive: primeActive ?? this.primeActive,
      doorMode: doorMode ?? this.doorMode,
      doorLeftS: doorLeftS ?? this.doorLeftS,
      cookRunS: cookRunS ?? this.cookRunS,
      totalRunS: totalRunS ?? this.totalRunS,
      wifiIp: wifiIp ?? this.wifiIp,
      wifiSsid: wifiSsid ?? this.wifiSsid,
      grillWifiStaUp: grillWifiStaUp ?? this.grillWifiStaUp,
      lanHostname: lanHostname ?? this.lanHostname,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      commsFw: commsFw ?? this.commsFw,
      fwTarget: fwTarget ?? this.fwTarget,
      fwInstallComms: fwInstallComms ?? this.fwInstallComms,
      fwInstallCore: fwInstallCore ?? this.fwInstallCore,
      fwCatComms: fwCatComms ?? this.fwCatComms,
      fwCatCore: fwCatCore ?? this.fwCatCore,
      fwCatChannel: fwCatChannel ?? this.fwCatChannel,
      fwCatOk: fwCatOk ?? this.fwCatOk,
      fwCatSeq: fwCatSeq ?? this.fwCatSeq,
      hwRevision: hwRevision ?? this.hwRevision,
      rtdStatus: rtdStatus ?? this.rtdStatus,
      rtdLastFault: rtdLastFault ?? this.rtdLastFault,
      smokerDisplayName: smokerDisplayName ?? this.smokerDisplayName,
      fwProgress: fwProgress ?? this.fwProgress,
      fwUpdateNote: fwUpdateNote ?? this.fwUpdateNote,
      unitsFahrenheit: unitsFahrenheit ?? this.unitsFahrenheit,
      themeDark: themeDark ?? this.themeDark,
      brightnessPct: brightnessPct ?? this.brightnessPct,
      backlightSleepMin: backlightSleepMin ?? this.backlightSleepMin,
      tzId: tzId ?? this.tzId,
      relightF: relightF ?? this.relightF,
      chamberCalOffsetF: chamberCalOffsetF ?? this.chamberCalOffsetF,
      firepotTc: firepotTc ?? this.firepotTc,
      firepotSensorError: firepotSensorError ?? this.firepotSensorError,
      resumePowerLoss: resumePowerLoss ?? this.resumePowerLoss,
      resumeMaxS: resumeMaxS ?? this.resumeMaxS,
      cookDiag: cookDiag ?? this.cookDiag,
      recipeWaiting: recipeWaiting ?? this.recipeWaiting,
      recipeWaitingName: recipeWaitingName ?? this.recipeWaitingName,
      recipeId: recipeId ?? this.recipeId,
      recipeLoadErr: recipeLoadErr ?? this.recipeLoadErr,
      recipeLoadErrId: recipeLoadErrId ?? this.recipeLoadErrId,
      recipeStatus: recipeStatus ?? this.recipeStatus,
      recipeStep: recipeStep ?? this.recipeStep,
      recipeStepCount: recipeStepCount ?? this.recipeStepCount,
      recipeRemainingS: recipeRemainingS ?? this.recipeRemainingS,
      recipeWaitTemp: recipeWaitTemp ?? this.recipeWaitTemp,
      recipeSuspended: recipeSuspended ?? this.recipeSuspended,
      recipeAwaitUser: recipeAwaitUser ?? this.recipeAwaitUser,
      recipeChoice: recipeChoice ?? this.recipeChoice,
      recipeChoiceN: recipeChoiceN ?? this.recipeChoiceN,
      recipeSkipMask: recipeSkipMask ?? this.recipeSkipMask,
      recipeRunId: recipeRunId ?? this.recipeRunId,
      meatProbeOn: meatProbeOn ?? this.meatProbeOn,
      meatProbeCalF: meatProbeCalF ?? this.meatProbeCalF,
      meatProbeProfile: meatProbeProfile ?? this.meatProbeProfile,
      meatProbeCurves: meatProbeCurves ?? this.meatProbeCurves,
      meatCalNames: meatCalNames ?? this.meatCalNames,
      meatCalUsed: meatCalUsed ?? this.meatCalUsed,
      pelletWarnPct: pelletWarnPct ?? this.pelletWarnPct,
      pelletCalEmptyMm: pelletCalEmptyMm ?? this.pelletCalEmptyMm,
      pelletCalFullMm: pelletCalFullMm ?? this.pelletCalFullMm,
      pelletTofEnabled: pelletTofEnabled ?? this.pelletTofEnabled,
      pelletSensorInstalled:
          pelletSensorInstalled ?? this.pelletSensorInstalled,
      childproofLockEnabled:
          childproofLockEnabled ?? this.childproofLockEnabled,
      childproofIdleMin: childproofIdleMin ?? this.childproofIdleMin,
      settingsApiAvailable: settingsApiAvailable ?? this.settingsApiAvailable,
      cloudConnected: cloudConnected ?? this.cloudConnected,
      haApiLinked: haApiLinked ?? this.haApiLinked,
      bleClientLinked: bleClientLinked ?? this.bleClientLinked,
      phoneLanLinked: phoneLanLinked ?? this.phoneLanLinked,
      tailnetLinked: tailnetLinked ?? this.tailnetLinked,
      phoneTunnelUp: phoneTunnelUp ?? this.phoneTunnelUp,
      waitingSmokerAck: waitingSmokerAck ?? this.waitingSmokerAck,
      mqttBrokerHost: mqttBrokerHost ?? this.mqttBrokerHost,
      bleLinkUp: bleLinkUp ?? this.bleLinkUp,
      lanLinkUp: lanLinkUp ?? this.lanLinkUp,
      vpnLinkUp: vpnLinkUp ?? this.vpnLinkUp,
      portalCloudVisible: portalCloudVisible ?? this.portalCloudVisible,
      portalCloudUp: portalCloudUp ?? this.portalCloudUp,
      activePath: activePath ?? this.activePath,
      activeTarget: activeTarget ?? this.activeTarget,
      pathHandover: pathHandover ?? this.pathHandover,
      grillBlePaired: grillBlePaired ?? this.grillBlePaired,
      grillBlePairingReady: grillBlePairingReady ?? this.grillBlePairingReady,
      grillDataLive: grillDataLive ?? this.grillDataLive,
      cloudViewLive: cloudViewLive ?? this.cloudViewLive,
      probesCloud: probesCloud ?? this.probesCloud,
      probesLocal: probesLocal ?? this.probesLocal,
    );
  }
}
