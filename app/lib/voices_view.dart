import 'package:atlas_core/atlas_core.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'format.dart';

/// 乗客の声。[lines] を渡すと、どの路線の声かも書く。
class VoiceList extends StatelessWidget {
  const VoiceList(this.voices, {super.key, this.lines});
  final List<Voice> voices;
  final List<String>? lines;

  @override
  Widget build(BuildContext context) {
    final c = context.km1;
    final small = Km1Text.caption1.copyWith(color: c.inkSecondary);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('計算の結果から作った、このアプリの中だけの声です。実在の人の声ではありません。', style: small),
      for (final (i, v) in voices.indexed)
        Container(
          padding: const EdgeInsets.symmetric(vertical: Km1Space.md),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.strokeSubtle))),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text([if (lines != null) lines![i], v.who].join('・'),
                    style: small),
                const SizedBox(height: Km1Space.xxs),
                Text(v.text, style: Km1Text.body1.copyWith(color: c.ink)),
                const SizedBox(height: Km1Space.xxs),
                Text('同じ思いの人は 1 日に約 ${rough(v.people)}$nbsp人', style: small),
                if (v.hint != null)
                  Text('直し方：${v.hint}',
                      style: Km1Text.caption1.copyWith(color: c.ink)),
              ]),
        ),
    ]);
  }
}
