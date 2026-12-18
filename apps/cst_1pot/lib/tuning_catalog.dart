/// Tunable keys from firmware (sources noted per section).
///
/// S3 apply: `firmware/s3-idf/main/link_s3.c` (`link_s3_apply_command_json`).
/// C5 radio: `firmware/c5-idf/main/link_task.c` (`apply_phone_radio_keys`,
/// `fw_update_accept`, `fw_manifest_check_accept`, recipe forward).
abstract final class TuningCatalog {
  static final List<HaTuningSection> sections = <HaTuningSection>[
    HaTuningSection(
      title: 'Cook targets',
      source: 'link_s3.c: h_setpoint, h_p_level',
      fields: [
        TuningField.number(
          id: 'setpoint_f',
          label: 'Chamber setpoint F',
          unit: 'F',
          min: 140,
          max: 450,
          liveKey: 'setpoint_f',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Smith PID',
      source: 'link_s3.c: h_pid; cook_settings.c clamp',
      fields: [
        TuningField.number(
          id: 'pid_pb',
          label: 'PID Pb',
          min: 10,
          max: 200,
          liveKey: 'pid_pb',
        ),
        TuningField.number(
          id: 'pid_ti',
          label: 'PID Ti',
          min: 1,
          max: 600,
          liveKey: 'pid_ti',
        ),
        TuningField.number(
          id: 'pid_td',
          label: 'PID Td',
          min: 0,
          max: 120,
          liveKey: 'pid_td',
        ),
        TuningField.number(
          id: 'pid_tau',
          label: 'PID tau',
          min: 1,
          max: 600,
          liveKey: 'pid_tau',
        ),
        TuningField.number(
          id: 'pid_theta',
          label: 'PID theta',
          min: 0,
          max: 120,
          liveKey: 'pid_theta',
        ),
        TuningField.number(
          id: 'pid_center_factor',
          label: 'PID center factor',
          min: 0,
          max: 1,
          decimals: 6,
          liveKey: 'pid_center_factor',
        ),
        TuningField.number(
          id: 'pid_stable_window_f',
          label: 'PID stable window F',
          unit: 'F',
          min: 0,
          max: 50,
          liveKey: 'pid_stable_window_f',
        ),
        TuningField.integer(
          id: 'pid_control_phase',
          label: 'PID control phase',
          min: 0,
          max: 2,
          liveKey: 'pid_control_phase',
        ),
        TuningField.bool_(
          id: 'pid_testing_mode',
          label: 'PID testing mode',
          liveKey: 'pid_testing_mode',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Keep-fire (Heat)',
      source: 'link_s3.c: h_keepfire',
      fields: [
        TuningField.number(
          id: 'heat_min_on_s',
          label: 'Keep-fire min ON',
          unit: 's',
          min: 0.5,
          max: 10,
          liveKey: 'heat_min_on_s',
        ),
        TuningField.number(
          id: 'heat_max_off_s',
          label: 'Keep-fire max OFF',
          unit: 's',
          min: 10,
          max: 30,
          liveKey: 'heat_max_off_s',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Smoke P-level OFF seconds',
      source: 'link_s3.c: h_p_off (p_off_index + p_off_s)',
      fields: [
        TuningField.pOff(index: 0, label: 'P0 OFF s', min: 10, max: 240),
        TuningField.pOff(index: 1, label: 'P1 OFF s', min: 10, max: 240),
        TuningField.pOff(index: 2, label: 'P2 OFF s', min: 10, max: 240),
        TuningField.pOff(index: 3, label: 'P3 OFF s', min: 10, max: 240),
        TuningField.pOff(index: 4, label: 'P4 OFF s', min: 10, max: 240),
        TuningField.pOff(index: 5, label: 'Adaptive OFF s', min: 10, max: 250),
      ],
    ),
    HaTuningSection(
      title: 'Relight and chamber',
      source: 'link_s3.c: h_relight, h_chamber_cal, h_firepot_tc',
      fields: [
        TuningField.number(
          id: 'relight_f',
          label: 'Relight threshold',
          unit: 'F',
          min: 122,
          max: 932,
          liveKey: 'relight_f',
        ),
        TuningField.number(
          id: 'chamber_cal_offset_f',
          label: 'Chamber RTD cal offset',
          unit: 'F',
          min: -30,
          max: 30,
          liveKey: 'chamber_cal_offset_f',
        ),
        TuningField.bool_(
          id: 'firepot_tc',
          label: 'Firepot thermocouple',
          liveKey: 'firepot_tc',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Meat probes',
      source: 'link_s3.c: h_meat_probe; meat_probe_settings.c',
      fields: [
        TuningField.meatEnabled(probe: 1),
        TuningField.meatCal(probe: 1),
        TuningField.meatEnabled(probe: 2),
        TuningField.meatCal(probe: 2),
        TuningField.meatEnabled(probe: 3),
        TuningField.meatCal(probe: 3),
        TuningField.meatEnabled(probe: 4),
        TuningField.meatCal(probe: 4),
      ],
    ),
    HaTuningSection(
      title: 'Pellet level sensor',
      source: 'link_s3.c: h_pellet_*; pellet_settings.cpp',
      requiresPelletHardware: true,
      fields: [
        TuningField.number(
          id: 'pellet_warn_pct',
          label: 'Low pellet warn',
          unit: '%',
          min: 5,
          max: 50,
          liveKey: 'pellet_warn_pct',
        ),
        TuningField.number(
          id: 'pellet_empty_mm',
          label: 'Cal empty distance',
          unit: 'mm',
          min: 20,
          max: 400,
          liveKey: 'pellet_empty_mm',
        ),
        TuningField.number(
          id: 'pellet_full_mm',
          label: 'Cal full distance',
          unit: 'mm',
          min: 20,
          max: 200,
          liveKey: 'pellet_full_mm',
        ),
        TuningField.bool_(
          id: 'pellet_tof_enabled',
          label: 'ToF sensor enabled',
          liveKey: 'pellet_tof_enabled',
        ),
        TuningField.bool_(
          id: 'pellet_cal_live',
          label: 'Pellet cal live mode',
          liveKey: 'pellet_cal_live',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Panel display',
      source: 'link_s3.c: h_ui, h_childproof',
      fields: [
        TuningField.number(
          id: 'brightness_pct',
          label: 'Backlight',
          unit: '%',
          min: 10,
          max: 100,
          liveKey: 'brightness_pct',
        ),
        TuningField.bool_(
          id: 'units_f',
          label: 'Fahrenheit units',
          liveKey: 'units_f',
        ),
        TuningField.bool_(
          id: 'theme_dark',
          label: 'Dark theme',
          liveKey: 'theme_dark',
        ),
        TuningField.bool_(
          id: 'childproof_enabled',
          label: 'Childproof lock',
          liveKey: 'childproof_enabled',
        ),
        TuningField.integer(
          id: 'childproof_idle_min',
          label: 'Childproof idle lock',
          unit: 'min',
          min: 1,
          max: 30,
          liveKey: 'childproof_idle_min',
        ),
        TuningField.integer(
          id: 'childproof_pin',
          label: 'Childproof PIN',
          min: 0,
          max: 9999,
          liveKey: 'childproof_pin',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Prime and lighting',
      source: 'link_s3.c: h_prime, h_retry',
      fields: [
        TuningField.number(
          id: 'prime_s',
          label: 'Prime duration',
          unit: 's',
          min: 1,
          max: 600,
          liveKey: null,
        ),
        TuningField.actionBool(
          id: 'retry_light',
          label: 'Retry lighting now',
          payload: {'retry_light': true},
          liveKey: null,
        ),
        TuningField.bool_(
          id: 'prime_active',
          label: 'Cancel prime',
          payloadWhenFalse: {'prime_active': false},
          liveKey: 'prime_active',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Manual outputs (unsafe while cooking)',
      source: 'link_s3.c: h_manual',
      fields: [
        TuningField.bool_(
          id: 'fan_on',
          label: 'Fan',
          liveKey: 'fan_on',
        ),
        TuningField.bool_(
          id: 'manual_auger',
          label: 'Auger manual',
          cmdKey: 'manual_auger',
          liveKey: 'manual_auger',
        ),
        TuningField.bool_(
          id: 'manual_hotrod',
          label: 'Hotrod manual',
          cmdKey: 'manual_hotrod',
          liveKey: 'manual_hotrod',
        ),
      ],
    ),
    HaTuningSection(
      title: 'Communications (C5)',
      source: 'link_task.c: apply_phone_radio_keys, fw_update_accept',
      fields: [
        TuningField.text(
          id: 'smoker_name',
          label: 'Controller display name',
          maxLen: 31,
          liveKey: 'smoker_display_name',
        ),
        TuningField.bool_(
          id: 'mqtt_enable',
          label: 'Portal cloud publish',
          liveKey: null,
        ),
        TuningField.bool_(
          id: 'ble_local',
          label: 'BLE for local phone link',
          liveKey: null,
        ),
        TuningField.actionBool(
          id: 'fw_manifest_check',
          label: 'Check firmware catalog',
          payload: {'fw_manifest_check': true},
          liveKey: null,
        ),
        TuningField.actionBool(
          id: 'fw_update',
          label: 'Start firmware update',
          payload: {'fw_update': true, 'fw_target': 'both'},
          liveKey: null,
        ),
      ],
    ),
  ];

  /// Keys accepted by firmware but intentionally omitted from Apply UI.
  static const omittedKeys = <TuningOmitted>[
    TuningOmitted('go', 'Cook on/off', 'link_s3.c h_go — use Control tab'),
    TuningOmitted('cook_mode', 'Heat/Smoke/Off', 'link_s3.c h_cook_mode — Control tab'),
    TuningOmitted('p_level', 'P-level select', 'link_s3.c h_p_level — Control tab'),
    TuningOmitted(
      'p_off_s',
      'Full OFF array',
      'Use per-level rows; firmware also accepts JSON array',
    ),
    TuningOmitted('factory_reset', 'Factory reset', 'Destructive — Settings only'),
    TuningOmitted(
      'recipe_catalog / recipe_document',
      'Recipe deploy',
      'Recipes tab / HA recipe store',
    ),
    TuningOmitted(
      'recipe_probes_payload',
      'Recipe probe inject',
      'Executor-only JSON blob',
    ),
    TuningOmitted('wifi_pass / mqtt_pass', 'Secrets', 'h_reject_secret on S3'),
    TuningOmitted('time_unix / tz_off_min', 'Phone clock', 'h_phone_time panel sync'),
    TuningOmitted('panel_reset', 'Panel UI reset', 'h_panel_reset — rare service action'),
    TuningOmitted(
      'cloud_mqtt_broker/user/pass',
      'Cloud creds',
      'Portal push only; not tunable scalars',
    ),
    TuningOmitted('cloud_refresh', 'Cloud refresh', 'Boolean trigger, portal cred path'),
  ];
}

class HaTuningSection {
  const HaTuningSection({
    required this.title,
    required this.source,
    required this.fields,
    this.requiresPelletHardware = false,
  });

  final String title;
  final String source;
  final List<TuningField> fields;

  /// Hidden on boards that do not have the hopper ToF sensor.
  final bool requiresPelletHardware;
}

enum TuningFieldKind { number, integer, bool, text, pOff, action }

class TuningField {
  const TuningField._({
    required this.id,
    required this.label,
    required this.kind,
    this.unit,
    this.min,
    this.max,
    this.decimals = 1,
    this.liveKey,
    this.cmdKey,
    this.pOffIndex,
    this.meatProbe,
    this.meatCal = false,
    this.payload,
    this.payloadWhenFalse,
    this.maxLen,
  });

  final String id;
  final String label;
  final TuningFieldKind kind;
  final String? unit;
  final double? min;
  final double? max;
  final int decimals;
  final String? liveKey;
  final String? cmdKey;
  final int? pOffIndex;
  final int? meatProbe;
  final bool meatCal;
  final Map<String, dynamic>? payload;
  final Map<String, dynamic>? payloadWhenFalse;
  final int? maxLen;

  String get applyKey => cmdKey ?? id;

  factory TuningField.number({
    required String id,
    required String label,
    required double min,
    required double max,
    String? unit,
    int decimals = 1,
    String? liveKey,
  }) =>
      TuningField._(
        id: id,
        label: label,
        kind: TuningFieldKind.number,
        unit: unit,
        min: min,
        max: max,
        decimals: decimals,
        liveKey: liveKey,
      );

  factory TuningField.integer({
    required String id,
    required String label,
    required int min,
    required int max,
    String? unit,
    String? liveKey,
  }) =>
      TuningField._(
        id: id,
        label: label,
        kind: TuningFieldKind.integer,
        unit: unit,
        min: min.toDouble(),
        max: max.toDouble(),
        decimals: 0,
        liveKey: liveKey,
      );

  factory TuningField.bool_({
    required String id,
    required String label,
    String? liveKey,
    String? cmdKey,
    Map<String, dynamic>? payloadWhenFalse,
  }) =>
      TuningField._(
        id: id,
        label: label,
        kind: TuningFieldKind.bool,
        liveKey: liveKey,
        cmdKey: cmdKey,
        payloadWhenFalse: payloadWhenFalse,
      );

  factory TuningField.text({
    required String id,
    required String label,
    required int maxLen,
    String? liveKey,
  }) =>
      TuningField._(
        id: id,
        label: label,
        kind: TuningFieldKind.text,
        maxLen: maxLen,
        liveKey: liveKey,
      );

  factory TuningField.pOff({
    required int index,
    required String label,
    required double min,
    required double max,
  }) =>
      TuningField._(
        id: 'p_off_$index',
        label: label,
        kind: TuningFieldKind.pOff,
        pOffIndex: index,
        min: min,
        max: max,
        decimals: 0,
        liveKey: 'p_off_s',
      );

  factory TuningField.meatEnabled({required int probe}) => TuningField._(
        id: 'meat_${probe}_on',
        label: 'P$probe enabled',
        kind: TuningFieldKind.bool,
        meatProbe: probe,
        liveKey: 'meat_probe_en',
      );

  factory TuningField.meatCal({required int probe}) => TuningField._(
        id: 'meat_${probe}_cal',
        label: 'P$probe cal offset',
        kind: TuningFieldKind.number,
        meatProbe: probe,
        meatCal: true,
        min: -50,
        max: 50,
        decimals: 1,
        liveKey: 'meat_probe_cal_f',
      );

  factory TuningField.actionBool({
    required String id,
    required String label,
    required Map<String, dynamic> payload,
    String? liveKey,
  }) =>
      TuningField._(
        id: id,
        label: label,
        kind: TuningFieldKind.action,
        payload: payload,
        liveKey: liveKey,
      );

  Map<String, dynamic>? buildPayload(String raw, {bool? boolVal}) {
    switch (kind) {
      case TuningFieldKind.number:
        final v = double.tryParse(raw.trim());
        if (v == null) return null;
        if (meatCal && meatProbe != null) {
          return {
            'meat_probe': meatProbe,
            'meat_probe_cal_f': v,
          };
        }
        return {applyKey: v};
      case TuningFieldKind.integer:
        final v = int.tryParse(raw.trim());
        if (v == null) return null;
        if (id == 'childproof_pin') {
          return {'childproof_pin': v};
        }
        return {applyKey: v};
      case TuningFieldKind.text:
        final t = raw.trim();
        if (t.isEmpty) return null;
        return {applyKey: t};
      case TuningFieldKind.pOff:
        final v = double.tryParse(raw.trim());
        if (v == null || pOffIndex == null) return null;
        return {'p_off_index': pOffIndex, 'p_off_s': v};
      case TuningFieldKind.bool:
        final on = boolVal ?? false;
        if (payloadWhenFalse != null && !on) {
          return Map<String, dynamic>.from(payloadWhenFalse!);
        }
        if (meatProbe != null && !meatCal) {
          return {'meat_probe': meatProbe, 'meat_probe_on': on};
        }
        return {applyKey: on};
      case TuningFieldKind.action:
        return payload != null ? Map<String, dynamic>.from(payload!) : null;
    }
  }
}

class TuningOmitted {
  const TuningOmitted(this.key, this.label, this.reason);
  final String key;
  final String label;
  final String reason;
}