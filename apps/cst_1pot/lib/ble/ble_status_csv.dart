import '../models/esphome_entities.dart';

/// Parsed BLE status notify (see `sc_cst1_ble_notify_status` in firmware).
class BleStatusCsv {
  BleStatusCsv({
    required this.chamberF,
    required this.firepotF,
    required this.setpointF,
    required this.go,
    required this.cookMode,
    required this.pLevel,
    required this.augerOn,
    required this.hotrodOn,
    required this.primeActive,
    required this.statusMsg,
    this.controllerStep = '',
  });

  final double? chamberF;
  final double? firepotF;
  final double? setpointF;
  final bool go;
  final String cookMode;
  final String pLevel;
  final bool augerOn;
  final bool hotrodOn;
  final bool primeActive;
  final String statusMsg;

  /// Step the controller is showing. Empty when this firmware does not echo one.
  final String controllerStep;

  static const _stepNames = <String, String>{
    '1': 'Confirm code',
    '2': 'Waiting for a name',
    '3': 'Online account',
    '4': 'Online access saved',
    '5': 'Discovering Wifi Networks',
    '6': 'Choose Wifi Network on phone',
    '7': 'connecting to Wi-Fi',
  };

  static const _pLevels = Cs1PotEntities.pLevels;

  /// Status text may contain commas; only the first 14 fields are fixed.
  static BleStatusCsv? tryParse(String csv) {
    final trimmed = csv.trim();
    if (trimmed.isEmpty) return null;
    const fieldsBeforeStatus = 14;
    var idx = 0;
    final fields = <String>[];
    for (var n = 0; n < fieldsBeforeStatus; n++) {
      final next = trimmed.indexOf(',', idx);
      if (next < 0) {
        if (n < fieldsBeforeStatus - 1) return null;
        fields.add(trimmed.substring(idx));
        break;
      }
      fields.add(trimmed.substring(idx, next));
      idx = next + 1;
    }
    if (fields.length < fieldsBeforeStatus) return null;
    var statusMsg = idx < trimmed.length ? trimmed.substring(idx).trim() : '';
    var controllerStep = '';
    if (statusMsg.startsWith('~S') && statusMsg.length > 4 && statusMsg[3] == ' ') {
      controllerStep = _stepNames[statusMsg[2]] ?? '';
      statusMsg = statusMsg.substring(4).trim();
    }

    final chamberF = double.tryParse(fields[1].trim());
    final firepotF = double.tryParse(fields[3].trim());
    final setF = double.tryParse(fields[4].trim());
    final pIndex = int.tryParse(fields[7].trim()) ?? 0;
    final pLevel = _pLevels[pIndex.clamp(0, _pLevels.length - 1)];

    return BleStatusCsv(
      chamberF: chamberF,
      firepotF: firepotF,
      setpointF: setF,
      go: fields[5].trim() == '1',
      cookMode: fields[6].trim() == '1' ? 'Smoke' : 'Heat',
      pLevel: pLevel,
      augerOn: fields[8].trim() == '1',
      hotrodOn: fields[9].trim() == '1',
      primeActive: fields[10].trim() == '1',
      statusMsg: statusMsg,
      controllerStep: controllerStep,
    );
  }
}
