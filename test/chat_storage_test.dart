import 'dart:convert';

import 'package:baatly/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

Chat _again(Map<String, dynamic> j) => Chat.fromJson(jsonDecode(jsonEncode(j)) as Map<String, dynamic>);

void main() {
  Map<String, dynamic> chat() => Chat.fromJson({'id': 'a', 'name': 'Riya', 'msgs': <dynamic>[]}).toJson();

  test("A chat keeps its own colour and its own photo after a restart", () {
    final c = _again(chat())
      ..themePalette = 3
      ..themeWallpaper = 5
      ..themePhoto = '/x/wallpaper.jpg';
    final d = _again(c.toJson());
    expect((d.themePalette, d.themeWallpaper, d.themePhoto), (3, 5, '/x/wallpaper.jpg'));
  });

  test('Chats saved by older versions can still be read', () {
    expect(_again({...chat(), 'tp': '/x/old.jpg'}).themePhoto, '/x/old.jpg');
    expect(_again({...chat(), 'tp': 4}).themePalette, 4);
  });
}
