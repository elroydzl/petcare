import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';

/// PDF 导出的付费墙（底部弹层）。
///
/// App 里原先没有付费墙样式可复用（`grep -i paywall|付费|premium` 零命中），
/// 所以按现有设计系统做一张简单的：标题 + 三条卖点 + 两个按钮。
/// 不复用任何外部付费组件，也不做伪支付流程 —— 点「了解专业版」只说明现状，
/// 由业主决定后面接什么。
class ProPaywallSheet extends StatelessWidget {
  const ProPaywallSheet({this.onLearnMore, super.key});

  final VoidCallback? onLearnMore;

  static const List<String> points = <String>[
    '完整健康档案 PDF：档案、体重趋势、用药、就诊、疫苗驱虫、日常记录一次汇出',
    '可打印、可分享给医生，字体已裁剪，中文不乱码',
    '数据只在本机生成，不上传',
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(T.rCard)),
      ),
      padding: const EdgeInsets.fromLTRB(T.s5, T.s3, T.s5, T.s5),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: T.hairline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: T.s4),
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    '健康档案 PDF · 专业版',
                    style: TextStyle(
                      fontSize: T.h3,
                      fontWeight: FontWeight.w700,
                      color: T.ink,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('paywall-close'),
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close, size: 20, color: T.ink2),
                ),
              ],
            ),
            const SizedBox(height: T.s2),
            for (final String p in points)
              Padding(
                padding: const EdgeInsets.only(bottom: T.s2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(Icons.check, size: 15, color: T.brandInk),
                    ),
                    const SizedBox(width: T.s2),
                    Expanded(
                      child: Text(
                        p,
                        style: const TextStyle(
                          fontSize: T.bodyS,
                          color: T.ink2,
                          height: 1.6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: T.s3),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                key: const ValueKey('paywall-learn-more'),
                onPressed: onLearnMore ??
                    () {
                      ScaffoldMessenger.of(context)
                        ..clearSnackBars()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('专业版还没开通购买渠道，先记个意向。'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                    },
                style: FilledButton.styleFrom(
                  backgroundColor: T.brand,
                  foregroundColor: T.onSemantic,
                ),
                child: const Text('了解专业版'),
              ),
            ),
            const SizedBox(height: T.s2),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: TextButton(
                key: const ValueKey('paywall-later'),
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text(
                  '先用免费功能',
                  style: TextStyle(fontSize: T.bodyS, color: T.ink2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
