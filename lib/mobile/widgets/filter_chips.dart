import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:raven23/design/app_press_feedback.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import 'reveal_item.dart';

/// One of Home's chips: a filter that stays selected, or an action such as
/// Live TV or Categories that opens something.
class FilterChipSpec {
  const FilterChipSpec({
    required this.label,
    required this.onTap,
    this.selected = false,
    this.dropdown = false,
    this.icon,
    this.key,
  });

  final String label;
  final VoidCallback onTap;
  final bool selected;

  /// Opens a list (Categories ▾).
  final bool dropdown;
  final IconData? icon;
  final Key? key;
}

/// Home's filter row: pills that fill with ink when selected, the way the
/// TV lights its focused chip.
class FilterChips extends StatelessWidget {
  const FilterChips({
    required this.chips,
    this.expand = false,
    this.controller,
    super.key,
  });

  final List<FilterChipSpec> chips;
  final ScrollController? controller;
  /// Distributes a small action set evenly across the available width.
  final bool expand;

  /// The row's height: the pill's own 34 dp inside a 48 dp target.
  static const height = 48.0;
  static const pillHeight = 34.0;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    if (expand && chips.isNotEmpty) {
      return SizedBox(
        height: height,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Row(
            children: <Widget>[
              for (var index = 0; index < chips.length; index++) ...<Widget>[
                if (index > 0) const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: RevealItem(
                    index: index,
                    key: ValueKey<String>('filter-chip-${chips[index].label}-$index'),
                    child: ChoicePill(
                      spec: chips[index],
                      expanded: true,
                      key: chips[index].key,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) => RevealItem(
          index: index,
          key: ValueKey<String>('filter-chip-${chips[index].label}-$index'),
          child: ChoicePill(spec: chips[index], key: chips[index].key),
        ),
      ),
    );
  }
}

/// One pill: a filter that stays selected, or an action. Laid out by
/// [FilterChips] in a row, or on its own in a wrap of choices.
class ChoicePill extends StatelessWidget {
  const ChoicePill({required this.spec, this.expanded = false, super.key});

  final FilterChipSpec spec;
  final bool expanded;

  void _tap() {
    HapticFeedback.selectionClick();
    spec.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final selected = spec.selected;
    final foreground = selected ? palette.onFocus : palette.foreground;
    final icon = spec.icon;
    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      onTap: _tap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: SizedBox(
          height: FilterChips.height,
          child: Center(
            widthFactor: expanded ? null : 1,
            child: SizedBox(
              height: FilterChips.pillHeight,
              child: Material(
                color: selected ? palette.focusFill : palette.idleFill,
                borderRadius: BorderRadius.circular(AppRadii.chip),
                clipBehavior: Clip.antiAlias,
                child: AppPressFeedback(
                  child: InkWell(
                    onTap: _tap,
                    child: Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                        expanded ? 8 : (icon == null ? 14 : 11),
                        0,
                        expanded ? 8 : (spec.dropdown ? 10 : 14),
                        0,
                      ),
                      child: Row(
                        mainAxisSize:
                            expanded ? MainAxisSize.max : MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          if (icon != null) ...<Widget>[
                            Icon(icon, size: 16, color: foreground),
                            const SizedBox(width: 6),
                          ],
                          if (expanded)
                            Flexible(
                              fit: FlexFit.loose,
                              child: Text(
                                spec.label,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: AppType.semiBold,
                                  fontSize: 14,
                                  height: 1.1,
                                  color: foreground,
                                ),
                              ),
                            )
                          else
                            Text(
                              spec.label,
                              style: TextStyle(
                                fontFamily: AppType.semiBold,
                                fontSize: 14,
                                height: 1.1,
                                color: foreground,
                              ),
                            ),
                          if (spec.dropdown) ...<Widget>[
                            const SizedBox(width: 4),
                            Icon(
                              PhosphorIcons.caretDown(),
                              size: 14,
                              color: foreground,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
