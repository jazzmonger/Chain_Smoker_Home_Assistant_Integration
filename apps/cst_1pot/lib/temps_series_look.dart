import 'package:flutter/material.dart';

/// One saved Temps color string.
///
/// Slots are left, middle, right. An empty slot is a blank between commas.
/// `#EAB308` is the old one-color form: left slot and pill color.
/// `#EAB308,#22D3EE|#3B82F6` is left, middle, and a separate pill color.
/// `|#3B82F6` is an empty bar with a pill color.
final RegExp tempsSeriesLookPattern = RegExp(
  r'^((#[0-9A-F]{6})?(,(#[0-9A-F]{6})?){0,2})(\|#[0-9A-F]{6})?$',
);

bool tempsSeriesLookStoredOk(String value) {
  final s = value.trim().toUpperCase();
  if (!s.contains('#')) return false;
  return tempsSeriesLookPattern.hasMatch(s);
}

bool tempsSeriesSameColor(Color a, Color b) {
  return (a.toARGB32() & 0xFFFFFF) == (b.toARGB32() & 0xFFFFFF);
}

/// A saved Alert-at temperature. [on] is the pill switch.
class TempsSeriesAlert {
  const TempsSeriesAlert({required this.fahrenheit, this.on = true});

  final double fahrenheit;
  final bool on;
}

class TempsSeriesLook {
  const TempsSeriesLook({required this.slots, required this.graph});

  /// Left, middle, right. Null is an open slot.
  final List<Color?> slots;

  /// Graph line and pill outline.
  final Color graph;

  List<Color> get colors => [for (final c in slots) if (c != null) c];
}

Color? tempsSeriesColorFromHex(String hex) {
  final h = hex.trim().toUpperCase();
  if (!RegExp(r'^#[0-9A-F]{6}$').hasMatch(h)) return null;
  final v = int.tryParse(h.substring(1), radix: 16);
  if (v == null) return null;
  return Color(0xFF000000 | v);
}

String tempsSeriesColorHex(Color color) {
  final rgb = color.toARGB32() & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

List<Color?> tempsSeriesSlots([Color? a, Color? b, Color? c]) {
  return [a, b, c];
}

TempsSeriesLook parseTempsSeriesLook(String? stored, Color fallback) {
  final raw = (stored ?? '').trim().toUpperCase();
  final empty = TempsSeriesLook(
    slots: [fallback, null, null],
    graph: fallback,
  );
  if (!tempsSeriesLookStoredOk(raw)) return empty;
  final parts = raw.split('|');
  final pieces = parts[0].split(',');
  final slots = List<Color?>.filled(3, null);
  for (var i = 0; i < pieces.length && i < 3; i++) {
    if (pieces[i].isEmpty) continue;
    slots[i] = tempsSeriesColorFromHex(pieces[i]);
  }
  final filled = [for (final c in slots) if (c != null) c];
  final graph = parts.length > 1
      ? (tempsSeriesColorFromHex(parts[1]) ?? (filled.isEmpty ? fallback : filled.first))
      : (filled.isEmpty ? fallback : filled.first);
  if (filled.isEmpty && parts.length < 2) return empty;
  return TempsSeriesLook(slots: slots, graph: graph);
}

String encodeTempsSeriesLook(List<Color?> slots, Color graph) {
  final parts = <String>[];
  for (var i = 0; i < 3; i++) {
    final c = i < slots.length ? slots[i] : null;
    parts.add(c == null ? '' : tempsSeriesColorHex(c));
  }
  while (parts.isNotEmpty && parts.last.isEmpty) {
    parts.removeLast();
  }
  final g = tempsSeriesColorHex(graph);
  if (parts.isEmpty) return '|$g';
  if (parts.length == 1 && parts[0] == g) return g;
  return '${parts.join(',')}|$g';
}
