import 'package:flutter/material.dart';

/// 앱의 모든 단추가 같이 쓰는 둥글기.
const pillRadius = BorderRadius.all(Radius.circular(24));

/// [base] 색을 유지하면서 위는 조금 밝게, 아래는 조금 짙게 해서 볼록해 보이게 한다.
LinearGradient pillGradient(Color base) => LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [_shade(base, .07), _shade(base, -.05)],
);

Color _shade(Color color, double amount) {
  final hsl = HSLColor.fromColor(color);
  return hsl.withLightness((hsl.lightness + amount).clamp(0, 1)).toColor();
}

/// 단추 바탕(가는 테두리 + 위아래 그라데이션). [base] 가 없으면 색 없는 기본 단추다.
BoxDecoration pillDecoration(
  ColorScheme colors, {
  Color? base,
  BorderRadius radius = pillRadius,
}) => BoxDecoration(
  borderRadius: radius,
  border: Border.all(
    color: base == null ? colors.outlineVariant : _shade(base, -.09),
  ),
  gradient: base == null
      ? LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.surface, colors.surfaceContainerHighest],
        )
      : pillGradient(base),
);

/// Material 단추(FilledButton, IconButton 등)의 [ButtonStyle.backgroundBuilder] 에 넣어 [PillButton] 과 같은 바탕을 그린다.
/// [base] 가 null 을 돌려주거나 누를 수 없는 단추면 색 없는 바탕이 된다. 단추의 shape 도 [radius] 로 맞춰야 한다.
ButtonLayerBuilder pillBackground({
  Color? Function(ColorScheme colors, Set<WidgetState> states)? base,
  BorderRadius radius = pillRadius,
}) => (context, states, child) {
  final colors = Theme.of(context).colorScheme;
  // 누를 때의 물결이 바탕에 가려지지 않게 DecoratedBox 가 아니라 Ink 로 그린다.
  return Ink(
    decoration: pillDecoration(
      colors,
      base: states.contains(WidgetState.disabled)
          ? null
          : base?.call(colors, states),
      radius: radius,
    ),
    child: child,
  );
};

/// 앱 전체에서 쓰는 둥근 알약 모양 버튼. 음량 조절의 − / + 버튼과 같은 모양(연한 테두리 + 은은한 그라데이션)이다.
/// [label] 이 없으면 아이콘만, [icon] 이 없으면 글자만 있는 버튼이 된다. 여러 개를 이어 붙이려면 [PillGroup] 을 쓴다.
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.onPressed,
    this.icon,
    this.label,
    this.tooltip,
    this.selected = false,
    this.accent = false,
  }) : assert(icon != null || label != null);

  final VoidCallback? onPressed;
  final Widget? icon;
  final Widget? label;
  final String? tooltip;

  /// 지금 켜져 있는 상태(예: 재생 중)를 강조한다.
  final bool selected;

  /// 글자와 아이콘을 강조색으로 칠한다.
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final fg = enabled
        ? (selected || accent ? colors.primary : colors.onSurface)
        : colors.onSurface.withValues(alpha: .38);
    final decoration = pillDecoration(
      colors,
      base: selected ? colors.secondaryContainer : null,
    );
    Widget button = DecoratedBox(
      decoration: selected
          ? decoration.copyWith(border: Border.all(color: colors.primary))
          : decoration,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: pillRadius,
        child: InkWell(
          onTap: onPressed,
          borderRadius: pillRadius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40, minWidth: 40),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: label == null ? 10 : 14,
              ),
              child: IconTheme(
                data: IconThemeData(color: fg, size: 18),
                child: DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.labelLarge!
                      .copyWith(color: fg),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ?icon,
                      if (icon != null && label != null)
                        const SizedBox(width: 7),
                      if (label != null) Flexible(child: label!),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip != null) button = Tooltip(message: tooltip!, child: button);
    return Semantics(button: true, enabled: enabled, child: button);
  }
}

/// 여러 아이콘 버튼을 하나의 알약으로 묶는다(− | + 처럼 사이에 가는 선).
class PillGroup extends StatelessWidget {
  const PillGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: pillDecoration(colors),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Container(width: 1, height: 24, color: colors.outlineVariant),
            children[i],
          ],
        ],
      ),
    );
  }
}
