import 'dart:js_interop';

@JS('JSON.stringify')
external JSString? _jsonStringify(JSAny? value);

String? jsonStringifyJsObject(Object raw) {
  return _jsonStringify(raw as JSAny?)?.toDart;
}