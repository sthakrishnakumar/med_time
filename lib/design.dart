part of 'main.dart';

// TODO: Move English form and dashboard copy into generated localization resources.
const _addMedicine = 'Add medicine';
const _addProfile = 'Add profile';
const _profiles = 'Profiles';
const _medicine = 'Medicines';
const _alarms = 'Alarm settings';
const _all = 'Everyone';
const _save = 'Save changes';

/// Brand tokens shared by the shell, edit sheets and dose cards.
class _Palette {
  const _Palette();
  final ink = const Color(0xff122f35),
      muted = const Color(0xff526e72),
      paper = const Color(0xffffffff),
      bg = const Color(0xfff4f8f7),
      teal = const Color(0xff007569),
      mint = const Color(0xffd9f5ea),
      line = const Color(0xffe1ebe8),
      deep = const Color(0xff004842),
      coral = const Color(0xffffa881),
      peach = const Color(0xffffe9db),
      danger = const Color(0xffac3e35),
      lavender = const Color(0xffe8e4ff),
      violet = const Color(0xff6354ae),
      aqua = const Color(0xff97edd2);
}

class _Space {
  const _Space();
  final double xs = 4,
      s = 8,
      m = 12,
      l = 16,
      xl = 20,
      xxl = 24,
      lg = 32,
      button = 52,
      icon = 22,
      limit = 620;
}

extension _Design on BuildContext {
  _Palette get color => const _Palette();
  _Space get dimens => const _Space();
}

ThemeData _theme() {
  const c = _Palette();
  const d = _Space();
  final scheme = ColorScheme.fromSeed(
    seedColor: c.teal,
    primary: c.teal,
    surface: c.paper,
    onSurface: c.ink,
    onSurfaceVariant: c.muted,
    outlineVariant: c.line,
    secondaryContainer: c.mint,
  );
  final base = ThemeData(colorScheme: scheme);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(d.l),
    borderSide: BorderSide(color: c.line),
  );
  return base.copyWith(
    scaffoldBackgroundColor: c.bg,
    dividerColor: c.line,
    textTheme: base.textTheme.apply(bodyColor: c.ink, displayColor: c.ink),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.ink,
      centerTitle: false,
      scrolledUnderElevation: 0,
      titleTextStyle: base.textTheme.titleLarge?.merge(_title(c.ink, 21)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.paper,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: c.teal, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: Size(d.button, d.button),
        textStyle: base.textTheme.titleMedium?.copyWith(fontWeight: .w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(d.l)),
      ),
    ),
  );
}

TextStyle _title(Color color, [double size = 18]) => TextStyle(
  color: color,
  fontWeight: .w700,
  fontSize: size,
  letterSpacing: -.45,
);
Widget _gap(double n) => SizedBox(height: n, width: n);
Widget _box(BuildContext context, Widget child, {Color? tint}) {
  final c = context.color, d = context.dimens;
  return Container(
    padding: EdgeInsets.all(d.l),
    decoration: BoxDecoration(
      color: tint ?? c.paper,
      border: Border.all(color: c.line),
      borderRadius: BorderRadius.circular(d.xl),
    ),
    child: Material(type: MaterialType.transparency, child: child),
  );
}

/// Original vector artwork in a 170×160 view box. All coordinates are relative
/// to the painting surface, so the pill bottle stays crisp across densities.
class _Bottle extends CustomPainter {
  const _Bottle(this.c);
  final _Palette c;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 170, size.height / 160);
    void pill(
      double x,
      double y,
      double w,
      double h,
      double r,
      List<Color> colors, {
      bool vertical = false,
    }) {
      final rect = Rect.fromLTWH(x, y, w, h);
      final p = Paint();
      if (colors.length == 1) {
        p.color = colors.first;
      } else {
        p.shader = LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
          colors: colors,
        ).createShader(rect);
      }
      canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)), p);
    }

    void sparkle(double x, double y, double r) {
      final p = Path()
        ..moveTo(x, y - r)
        ..quadraticBezierTo(x, y, x + r, y)
        ..quadraticBezierTo(x, y, x, y + r)
        ..quadraticBezierTo(x, y, x - r, y)
        ..quadraticBezierTo(x, y, x, y - r);
      canvas.drawPath(p, Paint()..color = c.aqua);
    }

    canvas.drawCircle(
      const Offset(94, 80),
      64,
      Paint()..color = c.mint.withValues(alpha: .10),
    );
    canvas.drawCircle(
      const Offset(94, 80),
      75,
      Paint()
        ..color = c.mint.withValues(alpha: .20)
        ..style = .stroke,
    );
    sparkle(27, 38, 11);
    sparkle(151, 96, 8);
    sparkle(46, 12, 5);
    canvas.drawOval(
      const Rect.fromLTWH(22, 132, 120, 14),
      Paint()
        ..color = c.deep.withValues(alpha: .52)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.save();
    canvas.translate(93, 79);
    canvas.rotate(.27);
    pill(-29, -46, 58, 28, 8, [c.aqua, c.paper, c.mint]);
    pill(-41, -32, 82, 94, 18, [c.mint, c.paper, c.paper, c.aqua]);
    pill(-41, -14, 82, 56, 4, [c.aqua, c.mint, c.aqua]);
    pill(-17, 8, 34, 12, 4, [c.teal]);
    pill(-6, -3, 12, 34, 4, [c.teal]);
    pill(-36, -60, 72, 24, 7, [c.coral, c.peach, c.coral]);
    for (var x = -29.0; x < 33; x += 6) {
      pill(x, -56, 2, 16, 1, [c.paper.withValues(alpha: .52)]);
    }
    canvas.restore();
    canvas.save();
    canvas.translate(42, 116);
    canvas.rotate(-.65);
    pill(-31, -13, 62, 26, 13, [c.paper, c.mint, c.aqua], vertical: true);
    canvas.clipRect(const Rect.fromLTWH(-32, -14, 32, 28));
    pill(-31, -13, 62, 26, 13, [c.peach, c.coral, c.coral], vertical: true);
    canvas.restore();
    canvas.save();
    canvas.translate(130, 131);
    canvas.rotate(.25);
    pill(-16, -6, 32, 16, 9, [c.peach, c.coral], vertical: true);
    pill(-16, -10, 32, 15, 9, [c.paper, c.peach]);
    pill(-1, -9, 2, 13, 1, [c.coral]);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Bottle oldDelegate) => false;
}

/// Stable profile tint even across rebuilds or reordered lists.
Widget _avatar(BuildContext context, String name, {bool group = false}) {
  final c = context.color, d = context.dimens;
  final i = name.runes.first % 3;
  final ink = [c.violet, c.danger, c.teal][i];
  return CircleAvatar(
    radius: d.xl,
    backgroundColor: group ? c.mint : [c.lavender, c.peach, c.mint][i],
    child: group
        ? Icon(Icons.groups_2_outlined, color: c.teal)
        : Text(name.characters.first.toUpperCase(), style: _title(ink)),
  );
}

/// The same vector mark is used in the app header and exported at each native
/// launcher's pixel density. The clock face sits in the right half of a capsule.
class _Mark extends CustomPainter {
  const _Mark();
  @override
  void paint(Canvas canvas, Size size) {
    const c = _Palette();
    canvas.scale(size.width / 100, size.height / 100);
    canvas.translate(50, 50);
    canvas.rotate(-.78);
    final outline = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-39, -20, 78, 40),
      const Radius.circular(20),
    );
    canvas.drawRRect(outline, Paint()..color = c.paper);
    canvas.save();
    canvas.clipRRect(outline);
    canvas.drawRect(
      const Rect.fromLTWH(-40, -21, 39, 42),
      Paint()..color = c.aqua,
    );
    canvas.restore();
    canvas.drawLine(
      const Offset(-1, -20),
      const Offset(-1, 20),
      Paint()
        ..color = c.teal
        ..strokeWidth = 3,
    );
    canvas.translate(18, 0);
    canvas.rotate(.78);
    final hands = Paint()
      ..color = c.teal
      ..strokeCap = .round
      ..strokeWidth = 4;
    canvas.drawLine(const Offset(0, -10), Offset.zero, hands);
    canvas.drawLine(Offset.zero, const Offset(8, 4), hands);
    canvas.drawCircle(Offset.zero, 3, Paint()..color = c.coral);
  }

  @override
  bool shouldRepaint(_Mark oldDelegate) => false;
}

/// Render a square, opaque launcher asset from the in-app mark. Used by the
/// developer-only launcher export script without shipping an icon dependency.
void paintLauncher(Canvas canvas, Size size) {
  const c = _Palette();
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = LinearGradient(
        colors: [c.teal, c.deep],
        begin: .topLeft,
        end: .bottomRight,
      ).createShader(rect),
  );
  const _Mark().paint(canvas, size);
}
