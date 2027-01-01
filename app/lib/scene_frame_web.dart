import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

@JS('routeAtlasScene')
external set _scene(JSString value);

var _registered = false;

/// 3D の画面は別のページ（web/scene/）なので、枠の中に開く。場面は window を通して渡す。
Widget sceneFrame(Map<String, dynamic> scene) {
  _scene = jsonEncode(scene).toJS;
  if (!_registered) {
    _registered = true;
    ui_web.platformViewRegistry.registerViewFactory(
        'route-atlas-scene',
        (int _) => web.HTMLIFrameElement()
          ..src = 'scene/index.html'
          ..title = '3D の地図'
          ..style.border = '0'
          ..style.width = '100%'
          ..style.height = '100%');
  }
  return const HtmlElementView(viewType: 'route-atlas-scene');
}
