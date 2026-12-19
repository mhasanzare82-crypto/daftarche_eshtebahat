import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Retains the selected theme's original scaffold color behind the shared image.
class AppBackgroundTheme extends ThemeExtension<AppBackgroundTheme> {
  final Color baseColor;
  const AppBackgroundTheme(this.baseColor);

  @override
  AppBackgroundTheme copyWith({Color? baseColor}) =>
      AppBackgroundTheme(baseColor ?? this.baseColor);

  @override
  AppBackgroundTheme lerp(ThemeExtension<AppBackgroundTheme>? other, double t) {
    if (other is! AppBackgroundTheme) return this;
    return AppBackgroundTheme(Color.lerp(baseColor, other.baseColor, t)!);
  }
}

/// Shared app-wide background preferences. Opacity is normalized to 0..1.
final ValueNotifier<String?> appBackgroundImagePath = ValueNotifier<String?>(null);
final ValueNotifier<double> appBackgroundOpacity = ValueNotifier<double>(0.35);

class AppBackgroundLayer extends StatelessWidget {
  final Widget child;
  const AppBackgroundLayer({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final baseColor = Theme.of(context).extension<AppBackgroundTheme>()?.baseColor
        ?? Theme.of(context).colorScheme.surface;
    return ValueListenableBuilder<String?>(
      valueListenable: appBackgroundImagePath,
      builder: (context, imagePath, _) => ValueListenableBuilder<double>(
        valueListenable: appBackgroundOpacity,
        builder: (context, opacity, _) => Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: baseColor),
            if (imagePath != null && imagePath.isNotEmpty && opacity > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: opacity.clamp(0.0, 1.0).toDouble(),
                    child: Image.file(
                      File(imagePath),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            child,
          ],
        ),
      ),
    );
  }
}
