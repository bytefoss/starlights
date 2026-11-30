import 'package:flutter/material.dart';

/// WLED speaks colours as six-digit hex strings ("ffb464"); the app draws with [Color].

Color readHexColor(String hex) =>
    Color(0xFF000000 | int.parse(hex, radix: 16));

String formatHexColor(Color color) =>
    (color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');

Color readRgbColor(List<dynamic> rgb) =>
    Color.fromARGB(255, rgb[0] as int, rgb[1] as int, rgb[2] as int);

List<int> listRgbValues(Color color) {
  final argb = color.toARGB32();
  return [(argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF];
}

String mixHexColors(String fromHex, String toHex, double amount) => formatHexColor(
  Color.lerp(readHexColor(fromHex), readHexColor(toHex), amount)!,
);

/// The quick picks shown above every colour picker.
const quickColors = [
  ('Warm white', 'ffb464'),
  ('Gold', 'ffaa00'),
  ('White', 'ffffff'),
  ('Red', 'ff0000'),
  ('Orange', 'ff6a00'),
  ('Green', '00c832'),
  ('Cyan', '00c8ff'),
  ('Blue', '0040ff'),
  ('Purple', 'a000ff'),
  ('Pink', 'ff3c96'),
  ('Off', '000000'),
];
