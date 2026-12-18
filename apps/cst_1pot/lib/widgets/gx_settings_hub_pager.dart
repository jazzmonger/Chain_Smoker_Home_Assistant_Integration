import 'package:flutter/material.dart';

import '../more_ui.dart';

/// Panel-style Settings hub pager (Prev / page / Next).
class GxSettingsHubPager extends StatelessWidget {
  const GxSettingsHubPager({
    super.key,
    required this.pageIndex,
    required this.pageCount,
    required this.onPrev,
    required this.onNext,
  });

  final int pageIndex;
  final int pageCount;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final canPrev = pageIndex > 0;
    final canNext = pageIndex < pageCount - 1;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MoreUi.card,
        border: Border(top: BorderSide(color: MoreUi.border, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: canPrev ? onPrev : null,
                  child: Text(
                    '< Prev',
                    style: TextStyle(
                      color: canPrev ? MoreUi.crumbBlue : MoreUi.muted,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Text(
                '${pageIndex + 1} / $pageCount',
                style: TextStyle(color: MoreUi.text, fontSize: 14),
              ),
              Expanded(
                child: TextButton(
                  onPressed: canNext ? onNext : null,
                  child: Text(
                    'Next >',
                    style: TextStyle(
                      color: canNext ? MoreUi.crumbBlue : MoreUi.muted,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
