import 'package:material_ui/material_ui.dart';

/// ブラウザでないとき（試験など）の代わり。
Widget sceneFrame(Map<String, dynamic> scene) =>
    const Center(child: Text('3D はブラウザで開いたときだけ使えます'));
