part of 'regatta_3d_scenery_renderer.dart';

/// Détails des monuments et des ponts en qualité Ultra.
///
/// Les monuments les plus emblématiques sont entièrement redessinés ; les autres
/// reçoivent une surcouche d'architecture (arcades, fenêtres, corniches, flèches,
/// éclairage nocturne) par-dessus le volume commun à tous les niveaux.
extension _MonumentsUltra on Regatta3DSceneryRenderer {
  // ===========================================================================
  // OUTILS
  // ===========================================================================

  /// Ajoute un monument via [add] et, en Ultra, lui superpose [ultra]
  /// (ou le remplace entièrement si [replace]).
  void _landmark(
    List<RenderItem3D> items,
    void Function() add,
    void Function(Canvas canvas, double depth) ultra, {
    bool replace = false,
  }) {
    final index = items.length;
    add();
    if (!_ultra || items.length <= index) return;
    final base = items[index];
    items[index] = RenderItem3D(base.depth, (canvas) {
      if (!replace) base.draw(canvas);
      ultra(canvas, base.depth);
    });
  }

  Offset? _at(double x, double y, double z) => project(Vec3(x, y, z))?.pt;

  /// +1 sur la rive z positive, -1 sur l'autre : le fleuve est du côté -s.
  double _bankSide(double z) => z >= 0 ? 1.0 : -1.0;

  /// Teinte de pierre / métal : lumière ambiante puis brume.
  Color _tone(Color c, double depth, [double boost = 1.0]) =>
      theme.applyFog(theme.shade(c, boost), depth);

  /// Vitrage : chaud la nuit, sombre le jour.
  Color _glass(double depth, [int seed = 0]) {
    if (theme.lightsOn) {
      return theme.applyFog(
        seed % 5 == 0 ? const Color(0xFF5A4630) : const Color(0xFFFFD98A),
        depth,
      );
    }
    return _tone(const Color(0xFF26364A), depth);
  }

  void _poly(Canvas canvas, List<Vec3> points, Color color) {
    final path = Path();
    for (int i = 0; i < points.length; i++) {
      final p = project(points[i]);
      if (p == null) return;
      if (i == 0) {
        path.moveTo(p.pt.dx, p.pt.dy);
      } else {
        path.lineTo(p.pt.dx, p.pt.dy);
      }
    }
    path.close();
    _fillPaint.color = color;
    canvas.drawPath(path, _fillPaint);
  }

  /// Rectangle vertical dans le plan z.
  void _rect(Canvas canvas, double x0, double x1, double y0, double y1, double z, Color color) {
    _poly(canvas, [Vec3(x0, y0, z), Vec3(x1, y0, z), Vec3(x1, y1, z), Vec3(x0, y1, z)], color);
  }

  /// Segment 3D dont l'épaisseur est exprimée en mètres.
  void _bar(Canvas canvas, Vec3 a, Vec3 b, double width, Color color, {double minW = 0.6, double maxW = 9.0}) {
    final pa = project(a);
    final pb = project(b);
    if (pa == null || pb == null) return;
    _strokePaint
      ..color = color
      ..strokeWidth = (pa.scale * width).clamp(minW, maxW).toDouble()
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(pa.pt, pb.pt, _strokePaint);
  }

  void _dot(Canvas canvas, Vec3 at, double radius, Color color, {double minR = 0.8, double maxR = 7.0}) {
    final p = project(at);
    if (p == null) return;
    _fillPaint.color = color;
    canvas.drawCircle(p.pt, (p.scale * radius).clamp(minR, maxR).toDouble(), _fillPaint);
  }

  /// Point lumineux avec halo, uniquement quand l'éclairage public est allumé.
  void _lamp(Canvas canvas, Vec3 at, double radius, [Color color = const Color(0xFFFFD98A)]) {
    if (!theme.lightsOn) return;
    _dot(canvas, at, radius * 3.0, color.withOpacity(0.22), minR: 2.5, maxR: 16.0);
    _dot(canvas, at, radius, color, minR: 1.0, maxR: 5.0);
  }

  /// Baie en plein cintre (ou en ogive si [pointed]) posée dans le plan z.
  void _archWindow(Canvas canvas, double cx, double y0, double y1, double halfW, double z, Color color,
      {bool pointed = false}) {
    final spring = y1 - halfW * (pointed ? 1.6 : 1.0);
    final bl = _at(cx - halfW, y0, z);
    final br = _at(cx + halfW, y0, z);
    final sl = _at(cx - halfW, spring, z);
    final sr = _at(cx + halfW, spring, z);
    final tl = _at(cx - halfW, y1 - (pointed ? halfW * 0.5 : 0), z);
    final tr = _at(cx + halfW, y1 - (pointed ? halfW * 0.5 : 0), z);
    final top = _at(cx, y1, z);
    if (bl == null || br == null || sl == null || sr == null || tl == null || tr == null || top == null) return;
    final path = Path()
      ..moveTo(bl.dx, bl.dy)
      ..lineTo(sl.dx, sl.dy)
      ..quadraticBezierTo(tl.dx, tl.dy, top.dx, top.dy)
      ..quadraticBezierTo(tr.dx, tr.dy, sr.dx, sr.dy)
      ..lineTo(br.dx, br.dy)
      ..close();
    _fillPaint.color = color;
    canvas.drawPath(path, _fillPaint);
  }

  /// Série de baies régulières entre [x0] et [x1].
  void _archRow(Canvas canvas, double x0, double x1, double y0, double y1, int count, double z, double depth,
      {bool pointed = false, double fill = 0.6}) {
    final step = (x1 - x0) / count;
    for (int i = 0; i < count; i++) {
      _archWindow(canvas, x0 + step * (i + 0.5), y0, y1, step * fill * 0.5, z, _glass(depth, i + y0.toInt()),
          pointed: pointed);
    }
  }

  /// Corniche en saillie avec son ombre portée.
  void _cornice(Canvas canvas, double x0, double x1, double y, double z, double s, Color stone, double depth) {
    _rect(canvas, x0, x1, y - 0.55, y - 0.2, z - s * 0.06, Colors.black.withOpacity(0.22));
    _rect(canvas, x0 - 0.3, x1 + 0.3, y - 0.2, y + 0.35, z - s * 0.12, _tone(stone, depth, 1.12));
  }

  /// Coupole bombée : dégradé côté soleil, nervures, lanterne dorée.
  void _dome(
    Canvas canvas, {
    required double x,
    required double y,
    required double z,
    required double radius,
    required double height,
    required Color color,
    int ribs = 4,
    Color finial = const Color(0xFFE8B84A),
    bool onion = false,
  }) {
    final l = project(Vec3(x - radius, y, z));
    final r = project(Vec3(x + radius, y, z));
    final top = project(Vec3(x, y + height, z));
    if (l == null || r == null || top == null) return;
    final bulge = onion ? radius * 1.35 : radius;
    final cl = _at(x - bulge, y + height * 0.62, z);
    final cr = _at(x + bulge, y + height * 0.62, z);
    final nl = _at(x - radius * (onion ? 0.15 : 0.55), y + height, z);
    final nr = _at(x + radius * (onion ? 0.15 : 0.55), y + height, z);
    if (cl == null || cr == null || nl == null || nr == null) return;

    final path = Path()
      ..moveTo(l.pt.dx, l.pt.dy)
      ..cubicTo(cl.dx, cl.dy, nl.dx, nl.dy, top.pt.dx, top.pt.dy)
      ..cubicTo(nr.dx, nr.dy, cr.dx, cr.dy, r.pt.dx, r.pt.dy)
      ..close();
    final base = _tone(color, top.depth);
    final bounds = path.getBounds();
    _fillPaint.color = base;
    if (bounds.width > 6 && bounds.height > 4) {
      _fillPaint.shader = LinearGradient(
        colors: theme.sunDir.x >= 0
            ? [Ultra3DDetails.darken(base, 0.28), base, Ultra3DDetails.lighten(base, 0.24)]
            : [Ultra3DDetails.lighten(base, 0.24), base, Ultra3DDetails.darken(base, 0.28)],
      ).createShader(bounds);
    }
    canvas.drawPath(path, _fillPaint);
    _fillPaint.shader = null;

    _strokePaint
      ..color = Colors.black.withOpacity(0.18)
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.butt;
    for (int i = 1; i <= ribs; i++) {
      final t = i / (ribs + 1);
      final foot = Offset.lerp(l.pt, r.pt, t)!;
      final ctrl = Offset.lerp(cl, cr, t)!;
      final rib = Path()
        ..moveTo(foot.dx, foot.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, top.pt.dx, top.pt.dy);
      canvas.drawPath(rib, _strokePaint);
    }
    // Tambour et lanternon
    _bar(canvas, Vec3(x - radius, y, z), Vec3(x + radius, y, z), 0.45, _tone(color, top.depth, 1.25));
    _bar(canvas, Vec3(x, y + height, z), Vec3(x, y + height + radius * 0.34, z), 0.22, _tone(finial, top.depth));
    _dot(canvas, Vec3(x, y + height + radius * 0.36, z), radius * 0.07, _tone(finial, top.depth, 1.15));
  }

  /// Flèche à deux pans (un éclairé, un ombré) avec épi.
  void _spire(Canvas canvas, double x, double y0, double y1, double halfW, double z, Color color, double depth,
      {bool finial = true}) {
    final lit = _tone(color, depth, 1.16);
    final dark = _tone(color, depth, 0.74);
    final sunRight = theme.sunDir.x >= 0;
    _poly(canvas, [Vec3(x - halfW, y0, z), Vec3(x, y1, z), Vec3(x, y0, z)], sunRight ? dark : lit);
    _poly(canvas, [Vec3(x, y0, z), Vec3(x, y1, z), Vec3(x + halfW, y0, z)], sunRight ? lit : dark);
    if (finial) {
      _bar(canvas, Vec3(x, y1, z), Vec3(x, y1 + halfW * 0.6, z), 0.14, _tone(const Color(0xFFE8B84A), depth));
    }
  }

  /// Projecteurs en contre-plongée au pied d'un monument.
  void _floodlight(Canvas canvas, double x, double halfW, double height, double z,
      [Color color = const Color(0xFFFFC56E)]) {
    if (!theme.lightsOn) return;
    final a = _at(x - halfW, 0.4, z);
    final b = _at(x + halfW, 0.4, z);
    final c = _at(x + halfW * 0.8, height, z);
    final d = _at(x - halfW * 0.8, height, z);
    if (a == null || b == null || c == null || d == null) return;
    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(c.dx, c.dy)
      ..lineTo(d.dx, d.dy)
      ..close();
    final bounds = path.getBounds();
    if (bounds.height < 4) return;
    _fillPaint.color = Colors.white;
    _fillPaint.shader = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [color.withOpacity(theme.isNight ? 0.34 : 0.18), color.withOpacity(0.0)],
    ).createShader(bounds);
    canvas.drawPath(path, _fillPaint);
    _fillPaint.shader = null;
  }

  /// Statue dorée ou lion : petite silhouette sur socle.
  void _figure(Canvas canvas, double x, double y, double z, double h, Color color, double depth) {
    final c = _tone(color, depth);
    _poly(canvas, [Vec3(x - h * 0.22, y, z), Vec3(x + h * 0.22, y, z), Vec3(x, y + h * 0.72, z)], c);
    _dot(canvas, Vec3(x, y + h * 0.78, z), h * 0.13, c);
    _bar(canvas, Vec3(x, y + h * 0.55, z), Vec3(x + h * 0.34, y + h * 0.9, z), h * 0.08, c);
  }

  /// Garde-corps, réverbères, ombre sur l'eau : commun à tous les ponts.
  void _bridgeUltra(
    Canvas canvas, {
    required double x,
    required double deckY,
    required double halfW,
    required Color rail,
    required double depth,
    int lamps = 4,
  }) {
    if (depth > 190) return;
    final face = x - 2.3;
    final iron = _tone(rail, depth);

    _poly(canvas, [
      Vec3(x - 1.8, 0.02, -halfW),
      Vec3(x - 1.8, 0.02, halfW),
      Vec3(x + 2.6, 0.02, halfW),
      Vec3(x + 2.6, 0.02, -halfW),
    ], Colors.black.withOpacity(0.18));

    // Lisse haute + balustres
    _bar(canvas, Vec3(face, deckY + 0.9, -halfW), Vec3(face, deckY + 0.9, halfW), 0.14, iron, maxW: 3.0);
    if (depth < 130) {
      final count = (halfW * 1.4).round().clamp(12, 48).toInt();
      for (int i = 0; i <= count; i++) {
        final z = -halfW + 2 * halfW * (i / count);
        _bar(canvas, Vec3(face, deckY, z), Vec3(face, deckY + 0.9, z), 0.07, iron, maxW: 1.6);
      }
    }
    // Liseré lumineux sous le tablier
    _bar(canvas, Vec3(face, deckY - 1.1, -halfW), Vec3(face, deckY - 1.1, halfW), 0.10,
        theme.lightsOn ? const Color(0xFFFFE3A8).withOpacity(0.75) : Colors.black.withOpacity(0.25),
        maxW: 2.2);

    for (int i = 1; i <= lamps; i++) {
      final z = -halfW + 2 * halfW * (i / (lamps + 1));
      _bar(canvas, Vec3(face, deckY + 0.9, z), Vec3(face, deckY + 2.9, z), 0.13, iron, maxW: 2.2);
      _dot(canvas, Vec3(face, deckY + 3.05, z), 0.24, _tone(const Color(0xFFF3ECD8), depth), maxR: 3.5);
      _lamp(canvas, Vec3(face, deckY + 3.05, z), 0.26);
    }
  }

  // ===========================================================================
  // PARIS
  // ===========================================================================

  void _eiffelUltra(Canvas canvas, double x, double z, double depth) {
    final iron = theme.isNight
        ? theme.applyFog(const Color(0xFFE8B552), depth)
        : _tone(const Color(0xFF7A6552), depth);
    final ironDark = theme.isNight
        ? theme.applyFog(const Color(0xFF9C7430), depth)
        : _tone(const Color(0xFF52432F), depth);

    // Profil galbé : (hauteur, demi-largeur extérieure, demi-largeur intérieure)
    const profile = [
      [0.0, 11.0, 7.6],
      [7.0, 8.4, 5.4],
      [14.0, 6.4, 3.8],
      [21.0, 4.8, 2.6],
      [28.0, 3.7, 1.7],
      [44.0, 2.0, 0.6],
      [62.0, 0.8, 0.0],
    ];

    _floodlight(canvas, x, 12.0, 30.0, z - 1.0);

    // Piliers arrière (profondeur), puis façade
    for (final layer in [
      [z + 5.0, 1],
      [z, 0],
    ]) {
      final lz = layer[0].toDouble();
      final back = layer[1] == 1;
      final col = back ? ironDark : iron;
      for (int i = 0; i < profile.length - 1; i++) {
        final y0 = profile[i][0];
        final y1 = profile[i + 1][0];
        final o0 = profile[i][1];
        final o1 = profile[i + 1][1];
        final n0 = profile[i][2];
        final n1 = profile[i + 1][2];
        for (final sx in [-1.0, 1.0]) {
          _bar(canvas, Vec3(x + sx * o0, y0, lz), Vec3(x + sx * o1, y1, lz), 0.34, col, maxW: 5.0);
          _bar(canvas, Vec3(x + sx * n0, y0, lz), Vec3(x + sx * n1, y1, lz), 0.20, col, maxW: 3.2);
          if (!back && depth < 170) {
            _bar(canvas, Vec3(x + sx * o0, y0, lz), Vec3(x + sx * n1, y1, lz), 0.09, col, maxW: 1.4);
            _bar(canvas, Vec3(x + sx * n0, y0, lz), Vec3(x + sx * o1, y1, lz), 0.09, col, maxW: 1.4);
            _bar(canvas, Vec3(x + sx * o1, y1, lz), Vec3(x + sx * n1, y1, lz), 0.10, col, maxW: 1.6);
          }
        }
      }
    }

    // Plateformes avec garde-corps
    for (final deck in const [
      [14.0, 7.6],
      [28.0, 4.6],
      [52.0, 1.9],
    ]) {
      final y = deck[0];
      final w = deck[1];
      _rect(canvas, x - w, x + w, y - 0.6, y + 0.7, z - 0.3, iron);
      _bar(canvas, Vec3(x - w, y + 1.6, z - 0.4), Vec3(x + w, y + 1.6, z - 0.4), 0.10, iron, maxW: 1.6);
      for (int i = 0; i <= 8; i++) {
        final px = x - w + 2 * w * (i / 8);
        _bar(canvas, Vec3(px, y + 0.7, z - 0.4), Vec3(px, y + 1.6, z - 0.4), 0.06, iron, maxW: 1.0);
        _lamp(canvas, Vec3(px, y, z - 0.5), 0.14);
      }
    }

    // Grande arche ajourée entre les piliers
    final a = _at(x - 7.6, 0.6, z - 0.2);
    final b = _at(x + 7.6, 0.6, z - 0.2);
    final c = _at(x, 21.0, z - 0.2);
    final c2 = _at(x, 17.5, z - 0.2);
    if (a != null && b != null && c != null && c2 != null) {
      _strokePaint
        ..color = iron
        ..strokeWidth = 1.8;
      canvas.drawPath(Path()..moveTo(a.dx, a.dy)..quadraticBezierTo(c.dx, c.dy, b.dx, b.dy), _strokePaint);
      _strokePaint.strokeWidth = 1.0;
      canvas.drawPath(Path()..moveTo(a.dx, a.dy)..quadraticBezierTo(c2.dx, c2.dy, b.dx, b.dy), _strokePaint);
    }

    // Campanile, antenne, drapeau
    _dome(canvas, x: x, y: 62.0, z: z, radius: 1.3, height: 2.6, color: const Color(0xFF6B5B4E), ribs: 2);
    _bar(canvas, Vec3(x, 65.0, z), Vec3(x, 73.0, z), 0.16, iron, maxW: 2.4);

    if (theme.lightsOn) {
      final top = _at(x, 65.5, z);
      final head = project(Vec3(x, 65.5, z));
      if (top != null && head != null) {
        final angle = math.sin(elapsed * 0.8) * 0.7;
        final len = (head.scale * 22.0).clamp(30.0, 150.0).toDouble();
        for (final dir in [-1.0, 1.0]) {
          final beam = Path()
            ..moveTo(top.dx, top.dy)
            ..lineTo(top.dx + dir * math.cos(angle) * len, top.dy - 10 + math.sin(angle) * len * 0.3)
            ..lineTo(top.dx + dir * math.cos(angle) * len, top.dy + 6 + math.sin(angle) * len * 0.3)
            ..close();
          _fillPaint.color = const Color(0xFFFFF6C8).withOpacity(0.18);
          canvas.drawPath(beam, _fillPaint);
        }
      }
      _lamp(canvas, Vec3(x, 65.5, z), 0.6, const Color(0xFFFFF2B0));
      // Scintillement
      for (int i = 0; i < 36; i++) {
        final t = ((i * 37) % 100) / 100.0;
        final y = t * 58.0;
        final half = 10.0 * math.pow(1 - t, 1.9).toDouble() + 0.8;
        final px = x + (((i * 61) % 100) / 50.0 - 1.0) * half;
        if (math.sin(elapsed * 6.0 + i * 2.3) > 0.55) {
          _dot(canvas, Vec3(px, y, z - 0.5), 0.14, Colors.white, maxR: 2.2);
        }
      }
    }
  }

  void _arcDeTriompheUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 200) return;
    final f = z - side * 0.45;
    const stone = Color(0xFFE4D8C1);
    final shade = _tone(const Color(0xFF9C8E74), depth);

    // Intrados de la grande voûte
    _archWindow(canvas, x, 0.0, 16.0, 3.4, z - side * 0.05, _tone(const Color(0xFF4A4338), depth));
    _archWindow(canvas, x, 0.0, 14.6, 2.6, z - side * 0.08, _tone(const Color(0xFF6E6452), depth));
    _rect(canvas, x - 0.35, x + 0.35, 15.6, 17.2, f, _tone(stone, depth, 1.15));

    for (final sx in [-1.0, 1.0]) {
      final cx = x + sx * 7.25;
      // Haut-reliefs sculptés sur chaque pilier
      _rect(canvas, cx - 2.6, cx + 2.6, 3.4, 11.6, f, shade);
      _rect(canvas, cx - 2.2, cx + 2.2, 3.8, 11.2, f, _tone(const Color(0xFFCDBF9F), depth));
      for (int i = -1; i <= 1; i++) {
        _figure(canvas, cx + i * 1.3, 4.2, f - side * 0.05, i == 0 ? 6.0 : 4.6, const Color(0xFFAF9F82), depth);
      }
      _rect(canvas, cx - 2.0, cx + 2.0, 12.8, 16.0, f, shade);
      _rect(canvas, cx - 3.4, cx + 3.4, 0.0, 1.4, f, _tone(const Color(0xFFB9AC92), depth));
    }

    _cornice(canvas, x - 11.5, x + 11.5, 18.6, z - side * 0.3, side, stone, depth);
    _cornice(canvas, x - 11.5, x + 11.5, 23.0, z - side * 0.3, side, stone, depth);
    _cornice(canvas, x - 11.5, x + 11.5, 27.0, z - side * 0.3, side, stone, depth);
    // Frise et boucliers de l'attique
    for (int i = 0; i < 16; i++) {
      final px = x - 10.4 + i * 1.39;
      _bar(canvas, Vec3(px, 19.6, f), Vec3(px, 21.6, f), 0.34, shade, maxW: 2.6);
      if (i.isEven) _dot(canvas, Vec3(px + 0.7, 24.8, f), 0.5, shade, maxR: 4.0);
    }
    _floodlight(canvas, x, 11.0, 24.0, f - side * 0.1);
    if (theme.lightsOn) {
      final flicker = 1.0 + math.sin(elapsed * 11.0) * 0.18;
      _lamp(canvas, Vec3(x, 1.4, z - side * 0.8), 0.45 * flicker, const Color(0xFFFF9A2E));
    }
  }

  void _notreDameUltra(Canvas canvas, double x, double z, double depth) {
    if (depth > 210) return;
    final s = _bankSide(z);
    final f = z - s * 0.15;
    const stone = Color(0xFFD8CEBC);
    final shade = _tone(const Color(0xFF9B8F7C), depth);
    final dark = _tone(const Color(0xFF453F35), depth);

    // Toiture de la nef et arcs-boutants
    _poly(canvas, [Vec3(x - 4, 18, z + s * 2), Vec3(x, 23, z + s * 2), Vec3(x + 4, 18, z + s * 2)],
        _tone(const Color(0xFF55606A), depth));
    for (final sx in [-1.0, 1.0]) {
      for (int i = 0; i < 2; i++) {
        final foot = x + sx * (12.5 + i * 2.2);
        _bar(canvas, Vec3(foot, 0, z + s * 2), Vec3(foot, 9.0 - i * 2, z + s * 2), 0.7, shade);
        _bar(canvas, Vec3(foot, 9.0 - i * 2, z + s * 2), Vec3(x + sx * 10, 15.0 - i * 2, z), 0.45, shade);
        _spire(canvas, foot, 9.0 - i * 2, 12.0 - i * 2, 0.6, z + s * 2, stone, depth, finial: false);
      }
    }

    // Trois portails à voussures
    for (final dx in [-6.8, 0.0, 6.8]) {
      final w = dx == 0 ? 2.6 : 2.1;
      final h = dx == 0 ? 7.6 : 6.6;
      _archWindow(canvas, x + dx, 0, h, w, f, shade, pointed: true);
      _archWindow(canvas, x + dx, 0, h - 0.9, w - 0.55, f - s * 0.03, dark, pointed: true);
      _lamp(canvas, Vec3(x + dx, 2.4, f - s * 0.1), 0.3);
    }
    // Galerie des rois
    _cornice(canvas, x - 10, x + 10, 8.4, f, s, stone, depth);
    for (int i = 0; i < 20; i++) {
      _figure(canvas, x - 9.5 + i, 8.7, f - s * 0.15, 1.8, const Color(0xFFBBAF99), depth);
    }
    _cornice(canvas, x - 10, x + 10, 10.9, f, s, stone, depth);

    // Grande rose : couronnes et remplages
    final rose = project(Vec3(x, 14.4, f - s * 0.1));
    if (rose != null) {
      final r = (rose.scale * 2.9).clamp(3.0, 22.0).toDouble();
      _fillPaint.color = dark;
      canvas.drawCircle(rose.pt, r * 1.18, _fillPaint);
      _fillPaint.color = theme.lightsOn ? const Color(0xFFFFC46B) : _tone(const Color(0xFF3F55A8), depth);
      canvas.drawCircle(rose.pt, r, _fillPaint);
      _strokePaint
        ..color = _tone(stone, depth)
        ..strokeWidth = (r * 0.07).clamp(0.6, 1.8).toDouble();
      for (int i = 0; i < 12; i++) {
        final a = i * math.pi / 6;
        canvas.drawLine(rose.pt, rose.pt + Offset(math.cos(a), math.sin(a)) * r, _strokePaint);
      }
      canvas.drawCircle(rose.pt, r * 0.45, _strokePaint);
      canvas.drawCircle(rose.pt, r, _strokePaint);
    }
    _cornice(canvas, x - 10, x + 10, 18.0, f, s, stone, depth);

    // Tours : baies jumelles, abat-sons, pinacles
    for (final cx in [x - 7.0, x + 7.0]) {
      for (final dx in [-1.35, 1.35]) {
        _archWindow(canvas, cx + dx, 19.4, 27.6, 0.9, f, dark, pointed: true);
        for (double y = 20.4; y < 25.6; y += 1.2) {
          _bar(canvas, Vec3(cx + dx - 0.8, y, f - s * 0.05), Vec3(cx + dx + 0.8, y, f - s * 0.05), 0.12, shade,
              maxW: 1.4);
        }
      }
      _cornice(canvas, cx - 3, cx + 3, 30.0, f, s, stone, depth);
      for (final dx in [-2.9, 2.9]) {
        _spire(canvas, cx + dx, 30.3, 33.4, 0.45, f, stone, depth, finial: false);
      }
    }
    _spire(canvas, x, 22.0, 40.0, 1.3, z + s * 3.6, const Color(0xFF4A555F), depth);
    _bar(canvas, Vec3(x - 0.9, 37.6, z + s * 3.6), Vec3(x + 0.9, 37.6, z + s * 3.6), 0.14,
        _tone(const Color(0xFFE8B84A), depth));
    _floodlight(canvas, x, 10.0, 26.0, f - s * 0.2);
  }

  void _alexandreUltra(Canvas canvas, double x, double halfW, double depth) {
    _bridgeUltra(canvas,
        x: x, deckY: 6.2, halfW: halfW, rail: const Color(0xFFC9A648), depth: depth, lamps: 5);
    if (depth > 190) return;
    final face = x - 2.4;
    // Écoinçons et médaillon doré au centre de l'arche
    for (int i = 1; i < 12; i++) {
      final z = -halfW + 2 * halfW * (i / 12);
      final t = (z / halfW).abs();
      _bar(canvas, Vec3(face, 4.9, z), Vec3(face, 1.6 + 3.3 * (1 - t * t), z), 0.18,
          _tone(const Color(0xFF55687A), depth), maxW: 2.4);
    }
    _dot(canvas, Vec3(face, 5.5, 0), 0.9, _tone(const Color(0xFFE8B84A), depth), maxR: 9.0);
    // Renommées ailées dorées au sommet des pylônes
    for (final pz in [-_shoreZ + 0.5, _shoreZ - 0.5]) {
      _cornice(canvas, x - 1.6, x + 1.6, 14.5, pz - 1.3, 1.0, const Color(0xFFE5DAC4), depth);
      _figure(canvas, x, 15.0, pz, 4.2, const Color(0xFFFFCF4A), depth);
      for (final w in [-1.0, 1.0]) {
        _bar(canvas, Vec3(x, 17.4, pz), Vec3(x, 19.2, pz + w * 2.0), 0.34, _tone(const Color(0xFFFFCF4A), depth));
      }
      _lamp(canvas, Vec3(face, 12.0, pz), 0.35);
    }
  }

  // ===========================================================================
  // NEW YORK
  // ===========================================================================

  void _oneWtcUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 220) return;
    final f = z + side * 0.9;
    // Facettes triangulaires caractéristiques
    _poly(canvas, [Vec3(x - 5.2, 14, f), Vec3(x, 68, f), Vec3(x - 5.2, 68, f)],
        _tone(const Color(0xFF4F7FA8), depth).withOpacity(0.75));
    _poly(canvas, [Vec3(x + 5.2, 14, f), Vec3(x, 68, f), Vec3(x + 5.2, 68, f)],
        _tone(const Color(0xFFA9D6F0), depth).withOpacity(0.70));
    _bar(canvas, Vec3(x - 5.2, 14, f), Vec3(x, 68, f), 0.16, Colors.white.withOpacity(0.55));
    _bar(canvas, Vec3(x + 5.2, 14, f), Vec3(x, 68, f), 0.16, Colors.white.withOpacity(0.40));
    for (double y = 17; y < 67; y += 3.2) {
      _bar(canvas, Vec3(x - 5.2, y, f - side * 0.05), Vec3(x + 5.2, y, f - side * 0.05), 0.08,
          Colors.white.withOpacity(0.18), maxW: 1.0);
      if (theme.lightsOn) {
        for (int i = 0; i < 5; i++) {
          if ((i * 7 + y.toInt()) % 3 == 0) {
            _rect(canvas, x - 4.4 + i * 1.9, x - 3.4 + i * 1.9, y + 0.7, y + 1.7, f - side * 0.08, _glass(depth, 1));
          }
        }
      }
    }
    // Hall d'entrée et couronne de l'antenne
    _archRow(canvas, x - 6.2, x + 6.2, 0.2, 6.0, 5, z - side * 0.1, depth, fill: 0.7);
    _cornice(canvas, x - 6.5, x + 6.5, 14.0, z, side, const Color(0xFF8FB4CC), depth);
    for (int i = 0; i < 4; i++) {
      final w = 2.6 - i * 0.5;
      final y = 69.5 + i * 2.6;
      _bar(canvas, Vec3(x - w, y, z + side * 6), Vec3(x + w, y, z + side * 6), 0.18, _tone(const Color(0xFFD7EEFB), depth));
    }
    _lamp(canvas, Vec3(x, 86, z + side * 6), 0.6, const Color(0xFF9FE0FF));
  }

  void _empireStateUltra(Canvas canvas, double x, double z, double depth) {
    if (depth > 220) return;
    final s = _bankSide(z);
    final f = z - s * 0.12;
    const stone = Color(0xFFC9CFD6);
    final recess = _tone(const Color(0xFF55616F), depth);

    void tier(double halfW, double y0, double y1, int columns) {
      final step = (halfW * 2) / columns;
      for (int i = 0; i < columns; i++) {
        final cx = x - halfW + step * (i + 0.5);
        _rect(canvas, cx - step * 0.22, cx + step * 0.22, y0 + 1.0, y1 - 1.0, f, recess);
        if (theme.lightsOn) {
          for (double y = y0 + 1.8; y < y1 - 2.0; y += 3.0) {
            if ((i * 5 + y.toInt()) % 4 != 0) {
              _rect(canvas, cx - step * 0.16, cx + step * 0.16, y, y + 1.3, f - s * 0.03, _glass(depth, i));
            }
          }
        }
      }
      for (double y = y0 + 4; y < y1; y += 4) {
        _bar(canvas, Vec3(x - halfW, y, f - s * 0.06), Vec3(x + halfW, y, f - s * 0.06), 0.14,
            _tone(stone, depth), maxW: 1.4);
      }
      _cornice(canvas, x - halfW, x + halfW, y1, f, s, stone, depth);
    }

    // Ailes basses du podium
    for (final sx in [-1.0, 1.0]) {
      final cx = x + sx * 10.5;
      _rect(canvas, cx - 2.5, cx + 2.5, 0, 16, z, _tone(const Color(0xFFAEB6C0), depth));
      _cornice(canvas, cx - 2.5, cx + 2.5, 16, f, s, stone, depth);
      _archRow(canvas, cx - 2.3, cx + 2.3, 1.0, 13.5, 2, f, depth, fill: 0.5);
    }
    tier(8.0, 0, 36, 7);
    tier(5.2, 36, 52, 5);
    tier(2.6, 52, 62, 3);
    _archWindow(canvas, x, 0, 7.0, 2.2, f - s * 0.1, _glass(depth, 1));

    // Couronne Art déco étagée et mât
    final crown = theme.lightsOn ? const Color(0xFFFFE7A0) : const Color(0xFFD8DEE6);
    for (int i = 0; i < 3; i++) {
      final w = 2.0 - i * 0.55;
      _rect(canvas, x - w, x + w, 62.0 + i * 2.4, 64.4 + i * 2.4, f, theme.applyFog(crown, depth));
    }
    _bar(canvas, Vec3(x, 69.2, f), Vec3(x, 80.0, f), 0.24, _tone(const Color(0xFFE6EBF1), depth));
    for (double y = 70; y < 78; y += 2) {
      _bar(canvas, Vec3(x - 0.7, y, f), Vec3(x + 0.7, y, f), 0.10, _tone(const Color(0xFFBFC7D1), depth), maxW: 1.2);
    }
    _lamp(canvas, Vec3(x, 80.0, f), 0.45, Colors.redAccent);
    _floodlight(canvas, x, 8.0, 34.0, f - s * 0.1, const Color(0xFFFFE3A0));
  }

  void _libertyUltra(Canvas canvas, double x, double z, double depth) {
    final s = _bankSide(z);
    final f = z - s * 0.2;
    final stone = _tone(const Color(0xFFCFC4B2), depth);
    final stoneDark = _tone(const Color(0xFF998D7A), depth);
    final copper = _tone(const Color(0xFF6DBBA8), depth);
    final copperDark = _tone(const Color(0xFF3F8474), depth);

    // Fort étoilé
    _poly(canvas, [
      Vec3(x - 9.0, 0, f), Vec3(x + 9.0, 0, f), Vec3(x + 7.4, 3.0, f), Vec3(x - 7.4, 3.0, f),
    ], stoneDark);
    for (int i = 0; i < 5; i++) {
      final px = x - 7.4 + i * 3.7;
      _poly(canvas, [Vec3(px - 1.1, 3.0, f), Vec3(px, 4.4, f), Vec3(px + 1.1, 3.0, f)], stone);
    }
    // Piédestal à deux niveaux
    _poly(canvas, [
      Vec3(x - 4.8, 3.0, f), Vec3(x + 4.8, 3.0, f), Vec3(x + 3.8, 9.0, f), Vec3(x - 3.8, 9.0, f),
    ], stone);
    _cornice(canvas, x - 3.8, x + 3.8, 9.2, f, s, const Color(0xFFCFC4B2), depth);
    _rect(canvas, x - 3.0, x + 3.0, 9.4, 13.4, f, stone);
    _cornice(canvas, x - 3.2, x + 3.2, 13.7, f, s, const Color(0xFFCFC4B2), depth);
    _archRow(canvas, x - 2.8, x + 2.8, 9.8, 12.6, 4, f - s * 0.05, depth, fill: 0.55);
    _archWindow(canvas, x, 3.2, 7.4, 1.0, f - s * 0.05, _glass(depth, 1));

    // Corps drapé
    _poly(canvas, [
      Vec3(x - 2.7, 14, f), Vec3(x + 2.7, 14, f), Vec3(x + 1.8, 19, f),
      Vec3(x + 1.6, 23.2, f), Vec3(x - 1.4, 23.2, f), Vec3(x - 2.0, 19, f),
    ], copper);
    for (int i = 0; i < 5; i++) {
      final t = i / 4.0;
      _bar(canvas, Vec3(x - 2.2 + t * 4.4, 14.2, f - s * 0.05), Vec3(x - 0.8 + t * 1.8, 21.6, f - s * 0.05), 0.16,
          copperDark);
    }
    _bar(canvas, Vec3(x - 1.4, 22.8, f - s * 0.08), Vec3(x + 1.6, 16.6, f - s * 0.08), 0.5, copperDark);
    // Tablette au bras gauche
    _poly(canvas, [
      Vec3(x - 3.0, 18.2, f - s * 0.1), Vec3(x - 1.6, 17.8, f - s * 0.1),
      Vec3(x - 1.2, 21.0, f - s * 0.1), Vec3(x - 2.6, 21.4, f - s * 0.1),
    ], _tone(const Color(0xFF8FD0BF), depth));
    _bar(canvas, Vec3(x - 1.2, 22.4, f), Vec3(x - 2.4, 19.6, f), 0.75, copper);

    // Tête, visage et couronne à sept rayons
    _bar(canvas, Vec3(x, 23.0, f), Vec3(x, 24.2, f), 0.8, copper);
    _dot(canvas, Vec3(x, 24.9, f - s * 0.1), 1.15, copper, maxR: 11.0);
    _bar(canvas, Vec3(x - 1.0, 25.7, f - s * 0.15), Vec3(x + 1.0, 25.7, f - s * 0.15), 0.42, copperDark);
    for (int i = 0; i < 7; i++) {
      final a = math.pi * (0.12 + 0.76 * i / 6);
      _bar(canvas, Vec3(x + math.cos(a) * 1.0, 25.4 + math.sin(a) * 0.9, f),
          Vec3(x + math.cos(a) * 2.6, 25.4 + math.sin(a) * 2.5, f), 0.18, copper);
    }

    // Bras levé et flambeau vivant
    _bar(canvas, Vec3(x + 1.0, 22.6, f), Vec3(x + 2.4, 27.0, f), 0.8, copper);
    _bar(canvas, Vec3(x + 2.4, 27.0, f), Vec3(x + 2.9, 30.4, f), 0.55, copper);
    _bar(canvas, Vec3(x + 2.0, 30.5, f), Vec3(x + 3.8, 30.5, f), 0.42, _tone(const Color(0xFFD9A93E), depth));
    final flick = math.sin(elapsed * 9.0) * 0.28;
    _dot(canvas, Vec3(x + 2.9, 31.7, f), 2.3,
        const Color(0xFFFFB300).withOpacity(theme.lightsOn ? 0.32 : 0.16), maxR: 24.0);
    _poly(canvas, [
      Vec3(x + 2.1, 30.8, f), Vec3(x + 2.9 + flick, 33.6, f), Vec3(x + 3.7, 30.8, f),
    ], const Color(0xFFFFB42E));
    _poly(canvas, [
      Vec3(x + 2.5, 30.8, f), Vec3(x + 2.9 + flick * 0.5, 32.5, f), Vec3(x + 3.3, 30.8, f),
    ], const Color(0xFFFFF0A8));
    _floodlight(canvas, x, 8.0, 24.0, f - s * 0.1, const Color(0xFFBFF5E2));
  }

  void _brooklynUltra(Canvas canvas, double x, double halfW, double depth) {
    if (depth <= 190) {
      final face = x - 1.6;
      final towerZ = halfW * 0.72;
      const stone = Color(0xFFA99F8E);
      final dark = _tone(const Color(0xFF3B3A38), depth);
      for (final tz in [-towerZ, towerZ]) {
        // Doubles arches néogothiques, dessinées dans le plan du pylône
        for (final dz in [-0.62, 0.62]) {
          _poly(canvas, [
            Vec3(face, 10.0, tz + dz - 0.45), Vec3(face, 10.0, tz + dz + 0.45),
            Vec3(face, 20.5, tz + dz + 0.45), Vec3(face, 22.8, tz + dz), Vec3(face, 20.5, tz + dz - 0.45),
          ], dark);
        }
        for (final y in [9.4, 23.8, 26.0]) {
          _bar(canvas, Vec3(face, y, tz - 1.9), Vec3(face, y, tz + 1.9), 0.55, _tone(stone, depth, 1.18));
        }
        for (double y = 1.5; y < 8.5; y += 1.6) {
          _bar(canvas, Vec3(face, y, tz - 1.6), Vec3(face, y, tz + 1.6), 0.10, dark, maxW: 1.2);
        }
        // Haubans en éventail
        for (int i = 1; i <= 4; i++) {
          for (final dir in [-1.0, 1.0]) {
            _bar(canvas, Vec3(face, 25.4, tz), Vec3(face, 9.0, tz + dir * i * halfW * 0.085), 0.07,
                Colors.white.withOpacity(0.28), maxW: 1.0);
          }
        }
        _lamp(canvas, Vec3(face, 27.0, tz), 0.4, Colors.redAccent);
      }
    }
    _bridgeUltra(canvas, x: x, deckY: 8.6, halfW: halfW, rail: const Color(0xFF455A64), depth: depth, lamps: 6);
  }

  void _manhattanUltra(Canvas canvas, double x, double halfW, double depth) {
    if (depth <= 190) {
      final face = x - 1.6;
      final pz = _shoreZ * 0.58;
      final steel = _tone(const Color(0xFF7FA8CC), depth);
      for (final tz in [-pz, pz]) {
        for (double y = 10; y < 29; y += 4.8) {
          _bar(canvas, Vec3(face, y, tz - 1.2), Vec3(face, y + 4.8, tz + 1.2), 0.20, steel);
          _bar(canvas, Vec3(face, y, tz + 1.2), Vec3(face, y + 4.8, tz - 1.2), 0.20, steel);
          _bar(canvas, Vec3(face, y, tz - 1.4), Vec3(face, y, tz + 1.4), 0.24, steel);
        }
        _dome(canvas, x: face, y: 31.0, z: tz, radius: 0.9, height: 1.4, color: const Color(0xFF5E8AB5), ribs: 0);
        _lamp(canvas, Vec3(face, 33.4, tz), 0.35, Colors.redAccent);
      }
      // Treillis sous le tablier
      final count = 18;
      for (int i = 0; i < count; i++) {
        final z0 = -halfW + 2 * halfW * (i / count);
        final z1 = -halfW + 2 * halfW * ((i + 1) / count);
        _bar(canvas, Vec3(face, 7.0, z0), Vec3(face, 8.4, z1), 0.12, steel, maxW: 1.6);
        _bar(canvas, Vec3(face, 8.4, z0), Vec3(face, 7.0, z1), 0.12, steel, maxW: 1.6);
      }
      _bar(canvas, Vec3(face, 7.0, -halfW), Vec3(face, 7.0, halfW), 0.18, steel);
    }
    _bridgeUltra(canvas, x: x, deckY: 9.4, halfW: halfW, rail: const Color(0xFF3E6B94), depth: depth, lamps: 5);
  }

  // ===========================================================================
  // VENISE
  // ===========================================================================

  void _dogesPalaceUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 200) return;
    final f = z - side * 0.12;
    const marble = Color(0xFFEDE8DF);
    final dark = _tone(const Color(0xFF3F3934), depth);

    // Portique du rez-de-chaussée puis loggia gothique ajourée
    for (int i = 0; i < 11; i++) {
      final cx = x - 12.7 + i * 2.54;
      _archWindow(canvas, cx, 0.2, 4.2, 0.92, f, dark, pointed: true);
      if (theme.lightsOn) _lamp(canvas, Vec3(cx, 2.6, f - side * 0.05), 0.18);
    }
    _cornice(canvas, x - 14, x + 14, 4.7, f, side, marble, depth);
    for (int i = 0; i < 20; i++) {
      final cx = x - 13.3 + i * 1.4;
      _archWindow(canvas, cx, 5.0, 7.2, 0.5, f, dark, pointed: true);
      _dot(canvas, Vec3(cx + 0.7, 7.0, f - side * 0.04), 0.22, dark, maxR: 2.4);
    }
    _cornice(canvas, x - 14, x + 14, 7.7, f, side, marble, depth);

    // Losanges de marbre rose et grandes fenêtres
    for (int i = 0; i < 12; i++) {
      for (int j = 0; j < 4; j++) {
        final cx = x - 12.8 + i * 2.33 + (j.isOdd ? 1.16 : 0);
        final cy = 9.2 + j * 2.2;
        _poly(canvas, [
          Vec3(cx - 0.45, cy, f), Vec3(cx, cy + 0.65, f), Vec3(cx + 0.45, cy, f), Vec3(cx, cy - 0.65, f),
        ], _tone(const Color(0xFFF6E5DC), depth));
      }
    }
    for (int i = 0; i < 5; i++) {
      _archWindow(canvas, x - 10.6 + i * 5.3, 9.6, 14.8, 1.05, f - side * 0.05, _glass(depth, i), pointed: true);
    }
    // Merlons découpés en couronnement
    _cornice(canvas, x - 14, x + 14, 18.0, f, side, marble, depth);
    for (int i = 0; i < 22; i++) {
      _spire(canvas, x - 13.4 + i * 1.28, 18.2, 19.8, 0.42, f, marble, depth, finial: false);
    }
    // Coupoles de Saint-Marc
    for (final d in const [
      [-7.0, 3.0, 4.6],
      [7.0, 3.0, 4.6],
      [0.0, 3.9, 6.0],
    ]) {
      _dome(canvas,
          x: x + d[0], y: 18.6, z: z + side * 5, radius: d[1], height: d[2],
          color: const Color(0xFF8796A6), ribs: 5, onion: true);
    }
    _floodlight(canvas, x, 14.0, 14.0, f - side * 0.1);
  }

  void _campanileUltra(Canvas canvas, double x, double z, double depth) {
    if (depth > 220) return;
    final s = _bankSide(z);
    final f = z - s * 0.12;
    const marble = Color(0xFFEFECE6);
    for (final dx in [-2.8, -1.0, 1.0, 2.8]) {
      _bar(canvas, Vec3(x + dx, 1.0, f), Vec3(x + dx * 0.96, 30.6, f), 0.34, _tone(const Color(0xFF94452F), depth));
    }
    for (double y = 8; y < 30; y += 7) {
      _rect(canvas, x - 0.35, x + 0.35, y, y + 1.4, f - s * 0.05, _glass(depth, y.toInt()));
    }
    _archWindow(canvas, x, 0.0, 4.6, 1.3, f - s * 0.05, _tone(const Color(0xFF3F3029), depth));
    _cornice(canvas, x - 4.2, x + 4.2, 32.0, f, s, marble, depth);
    // Arcades du beffroi
    _archRow(canvas, x - 3.8, x + 3.8, 33.0, 37.8, 4, f - s * 0.05, depth, fill: 0.7);
    _cornice(canvas, x - 4.4, x + 4.4, 40.0, f, s, marble, depth);
    // Attique, horloge et flèche
    _dot(canvas, Vec3(x, 38.9, f - s * 0.1), 0.85, _tone(const Color(0xFF2E5C9A), depth), maxR: 8.0);
    _dot(canvas, Vec3(x, 38.9, f - s * 0.14), 0.4, _tone(const Color(0xFFE8B84A), depth), maxR: 4.0);
    _spire(canvas, x, 40.4, 54.0, 4.2, f, const Color(0xFF6E9C86), depth, finial: false);
    _figure(canvas, x, 54.0, f, 4.0, const Color(0xFFFFCF4A), depth);
    _floodlight(canvas, x, 4.6, 40.0, f - s * 0.1);
  }

  void _sighsUltra(Canvas canvas, double x, double halfW, double depth) {
    if (depth > 190) return;
    final face = x - 2.15;
    const stone = Color(0xFFF0ECE3);
    // Arche inférieure
    final l = _at(face, 0.4, -halfW * 0.9);
    final c = _at(face, 9.2, 0);
    final r = _at(face, 0.4, halfW * 0.9);
    if (l != null && c != null && r != null) {
      _strokePaint
        ..color = _tone(stone, depth)
        ..strokeWidth = 3.2;
      canvas.drawPath(Path()..moveTo(l.dx, l.dy)..quadraticBezierTo(c.dx, c.dy, r.dx, r.dy), _strokePaint);
    }
    // Pilastres et fenêtres grillagées
    for (int i = -4; i <= 4; i++) {
      final z = i * halfW * 0.22;
      _bar(canvas, Vec3(face, 5.6, z), Vec3(face, 9.7, z), 0.28, _tone(const Color(0xFFD5CEC0), depth));
    }
    for (final z in [-halfW * 0.33, halfW * 0.33, -halfW * 0.11, halfW * 0.11]) {
      _poly(canvas, [
        Vec3(face, 6.7, z - 0.9), Vec3(face, 6.7, z + 0.9), Vec3(face, 8.6, z + 0.9), Vec3(face, 8.6, z - 0.9),
      ], _glass(depth, 1));
      for (final dz in [-0.3, 0.3]) {
        _bar(canvas, Vec3(face - 0.02, 6.7, z + dz), Vec3(face - 0.02, 8.6, z + dz), 0.08, _tone(stone, depth),
            maxW: 1.2);
      }
    }
    // Fronton courbe
    final a = _at(face, 9.8, -halfW * 0.6);
    final top = _at(face, 13.2, 0);
    final b = _at(face, 9.8, halfW * 0.6);
    if (a != null && top != null && b != null) {
      _fillPaint.color = _tone(stone, depth);
      canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(top.dx, top.dy, b.dx, b.dy)
          ..close(),
        _fillPaint,
      );
    }
    _figure(canvas, face, 11.4, 0, 1.8, const Color(0xFFD5CEC0), depth);
  }

  void _rialtoUltra(Canvas canvas, double x, double halfW, double depth) {
    if (depth > 190) return;
    final face = x - 1.4;
    const marble = Color(0xFFEBE5DA);
    final stone = _tone(marble, depth);
    final dark = _tone(const Color(0xFF4A423A), depth);

    double deck(double z) {
      final t = (z / halfW).abs();
      return 4.4 + 2.6 * (1 - t * t);
    }

    // Échoppes à arcades montant vers le portique central
    for (int i = 1; i < 14; i++) {
      if (i == 7) continue;
      final z = -halfW + 2 * halfW * (i / 14);
      final y = deck(z);
      final w = halfW / 17;
      _poly(canvas, [Vec3(face, y, z - w), Vec3(face, y, z + w), Vec3(face, y + 2.6, z + w), Vec3(face, y + 2.6, z - w)],
          stone);
      _poly(canvas, [
        Vec3(face, y + 0.2, z - w * 0.55), Vec3(face, y + 0.2, z + w * 0.55),
        Vec3(face, y + 1.6, z + w * 0.55), Vec3(face, y + 2.1, z), Vec3(face, y + 1.6, z - w * 0.55),
      ], theme.lightsOn ? _glass(depth, i) : dark);
      _bar(canvas, Vec3(face, y + 2.8, z - w), Vec3(face, y + 2.8, z + w), 0.35,
          _tone(const Color(0xFFA9503B), depth));
    }
    // Portique central à fronton
    final y = deck(0);
    final w = halfW / 11;
    _poly(canvas, [Vec3(face, y, -w), Vec3(face, y, w), Vec3(face, y + 4.2, w), Vec3(face, y + 4.2, -w)], stone);
    _poly(canvas, [Vec3(face, y + 4.2, -w * 1.15), Vec3(face, y + 6.2, 0), Vec3(face, y + 4.2, w * 1.15)],
        _tone(const Color(0xFFD9D1C2), depth));
    _poly(canvas, [
      Vec3(face, y, -w * 0.45), Vec3(face, y, w * 0.45), Vec3(face, y + 2.6, w * 0.45),
      Vec3(face, y + 3.5, 0), Vec3(face, y + 2.6, -w * 0.45),
    ], dark);
    // Filet d'eau et claveaux sous l'arche
    for (int i = 2; i <= 8; i++) {
      final z = -halfW + 2 * halfW * (i / 10);
      _bar(canvas, Vec3(face, deck(z) - 1.2, z), Vec3(face, deck(z) - 0.2, z), 0.16, _tone(const Color(0xFFB9B1A2), depth));
    }
    _lamp(canvas, Vec3(face, y + 3.6, 0), 0.4);
  }

  // ===========================================================================
  // LE CAIRE
  // ===========================================================================

  void _pyramidsUltra(Canvas canvas, double x, double z, double side, double depth) {
    // Plateau de sable
    _poly(canvas, [
      Vec3(x - 22, 0, z - side * 3), Vec3(x + 40, 0, z - side * 3),
      Vec3(x + 34, 1.4, z + side * 2), Vec3(x - 18, 1.4, z + side * 2),
    ], _tone(const Color(0xFFD9B377), depth));

    void pyramid(double px, double pz, double half, double h) {
      final apex = Vec3(px, h, pz + side * half);
      final fl = Vec3(px - half, 0, pz);
      final fr = Vec3(px + half, 0, pz);
      final bl = Vec3(px - half, 0, pz + side * half * 2);
      _poly(canvas, [fl, fr, apex], theme.applyFog(_faceShade(const Color(0xFFE6C084), Vec3(0, 0.55, -side)), depth));
      _poly(canvas, [fl, bl, apex],
          theme.applyFog(_faceShade(const Color(0xFFB08850), const Vec3(-0.7, 0.55, 0)), depth));
      // Assises de pierre
      final courses = depth < 130 ? 14 : 8;
      for (int i = 1; i < courses; i++) {
        final t = i / courses;
        Vec3 up(Vec3 foot) => foot + (apex - foot) * t;
        final shadow = Colors.black.withOpacity(i.isEven ? 0.20 : 0.11);
        _bar(canvas, up(fl), up(fr), 0.10, shadow, maxW: 1.4);
        _bar(canvas, up(bl), up(fl), 0.10, shadow, maxW: 1.4);
      }
      // Arête éclairée et parement de calcaire au sommet
      _bar(canvas, fl, apex, 0.24, _tone(const Color(0xFFFFE2AC), depth, 1.1), maxW: 2.4);
      const cap = 0.80;
      Vec3 capAt(Vec3 foot) => foot + (apex - foot) * cap;
      _poly(canvas, [capAt(fl), capAt(fr), apex], _tone(const Color(0xFFF7E6C4), depth));
      _poly(canvas, [capAt(fl), capAt(bl), apex], _tone(const Color(0xFFCBB48C), depth));
      _lamp(canvas, apex, 0.35, const Color(0xFFFFE9A8));
    }

    pyramid(x, z, 14, 28);
    pyramid(x + 22, z + side * 6, 10, 21);
    pyramid(x + 34, z + side * 2, 5.5, 11);

    // Sphinx : corps couché, pattes, tête coiffée du némès
    final sz = z - side * 2.0;
    final sx = x - 17.0;
    final body = _tone(const Color(0xFFD2A765), depth);
    _poly(canvas, [
      Vec3(sx - 4.5, 0, sz), Vec3(sx + 3.5, 0, sz), Vec3(sx + 3.0, 2.8, sz),
      Vec3(sx - 2.0, 3.2, sz), Vec3(sx - 4.5, 2.0, sz),
    ], body);
    _bar(canvas, Vec3(sx + 2.0, 0.5, sz), Vec3(sx + 7.0, 0.5, sz), 1.0, body);
    _poly(canvas, [
      Vec3(sx + 1.2, 2.4, sz - side * 0.05), Vec3(sx + 4.8, 2.4, sz - side * 0.05),
      Vec3(sx + 4.0, 5.8, sz - side * 0.05), Vec3(sx + 2.0, 5.8, sz - side * 0.05),
    ], _tone(const Color(0xFFB88E52), depth));
    _dot(canvas, Vec3(sx + 3.0, 4.6, sz - side * 0.1), 0.9, _tone(const Color(0xFFE0B97C), depth), maxR: 8.0);
    _floodlight(canvas, x + 8, 30.0, 18.0, z - side * 3.2);
  }

  void _mosqueUltra(Canvas canvas, double x, double z, double depth) {
    final s = _bankSide(z);
    final f = z - s * 0.12;
    const sand = Color(0xFFE3C89D);
    const domeStone = Color(0xFFCBB18A);
    final dark = _tone(const Color(0xFF4A3826), depth);

    // Corps, appareil en bandes (ablaq) et merlons
    _rect(canvas, x - 12, x + 12, 0, 14, z, _tone(sand, depth));
    for (double y = 1.6; y < 13; y += 2.6) {
      _rect(canvas, x - 12, x + 12, y, y + 0.7, f, _tone(const Color(0xFFBF9466), depth));
    }
    for (int i = 0; i < 20; i++) {
      final cx = x - 11.4 + i * 1.2;
      _poly(canvas, [Vec3(cx - 0.45, 14, f), Vec3(cx, 15.4, f), Vec3(cx + 0.45, 14, f)], _tone(sand, depth, 1.08));
    }
    // Portail monumental
    _rect(canvas, x - 3.6, x + 3.6, 0, 13.6, f - s * 0.08, _tone(const Color(0xFFD8B884), depth));
    _archWindow(canvas, x, 0, 12.0, 2.6, f - s * 0.12, _tone(const Color(0xFF9A7650), depth), pointed: true);
    _archWindow(canvas, x, 0, 9.2, 1.7, f - s * 0.16, dark, pointed: true);
    _lamp(canvas, Vec3(x, 7.0, f - s * 0.2), 0.35);
    for (final dx in [-9.6, -6.4, 6.4, 9.6]) {
      _archWindow(canvas, x + dx, 4.0, 9.4, 0.95, f - s * 0.1, _glass(depth, dx.toInt()), pointed: true);
    }

    // Petits dômes, tambour ajouré et grand dôme
    for (final dx in [-7.6, 7.6]) {
      _dome(canvas, x: x + dx, y: 14.8, z: z + s * 2, radius: 2.6, height: 4.2, color: domeStone, ribs: 4, onion: true);
    }
    _rect(canvas, x - 6.0, x + 6.0, 14, 17.4, z + s * 1, _tone(const Color(0xFFD9BC8E), depth));
    _archRow(canvas, x - 5.8, x + 5.8, 14.6, 16.8, 8, z + s * 0.9, depth, fill: 0.5);
    _dome(canvas, x: x, y: 17.4, z: z + s * 1, radius: 6.0, height: 10.5, color: domeStone, ribs: 7, onion: true);

    // Minarets à deux balcons
    for (final dx in [-13.0, 13.0]) {
      final mx = x + dx;
      for (final seg in const [
        [0.0, 18.0, 1.5],
        [18.0, 28.0, 1.1],
        [28.0, 34.0, 0.75],
      ]) {
        final y0 = seg[0];
        final y1 = seg[1];
        final w = seg[2];
        _rect(canvas, mx - w, mx, y0, y1, f, _tone(sand, depth, theme.sunDir.x >= 0 ? 0.80 : 1.10));
        _rect(canvas, mx, mx + w, y0, y1, f, _tone(sand, depth, theme.sunDir.x >= 0 ? 1.10 : 0.80));
        _rect(canvas, mx - w * 0.25, mx + w * 0.25, y0 + 2.0, y0 + 4.4, f - s * 0.05, dark);
        // Balcon à encorbellement
        _poly(canvas, [
          Vec3(mx - w, y1 - 1.0, f), Vec3(mx + w, y1 - 1.0, f),
          Vec3(mx + w + 0.8, y1, f), Vec3(mx - w - 0.8, y1, f),
        ], _tone(const Color(0xFFBF9466), depth));
        _bar(canvas, Vec3(mx - w - 0.8, y1 + 0.8, f), Vec3(mx + w + 0.8, y1 + 0.8, f), 0.12, dark, maxW: 1.4);
        _lamp(canvas, Vec3(mx, y1 + 0.4, f - s * 0.1), 0.3, const Color(0xFF9CFFB8));
      }
      _dome(canvas, x: mx, y: 34.8, z: f, radius: 0.9, height: 2.6, color: domeStone, ribs: 2, onion: true);
      // Croissant
      _bar(canvas, Vec3(mx - 0.45, 39.0, f), Vec3(mx, 38.6, f), 0.16, _tone(const Color(0xFFE8B84A), depth));
      _bar(canvas, Vec3(mx, 38.6, f), Vec3(mx + 0.45, 39.0, f), 0.16, _tone(const Color(0xFFE8B84A), depth));
    }
    _floodlight(canvas, x, 15.0, 22.0, f - s * 0.25);
  }

  void _cairoTowerUltra(Canvas canvas, double x, double z, double depth) {
    if (depth > 220) return;
    final s = _bankSide(z);
    final f = z - s * 0.18;
    final lattice = _tone(const Color(0xFF8D7454), depth);
    for (double y = 1; y < 47; y += 3) {
      final w = 3.2 - 0.4 * (y / 48);
      _bar(canvas, Vec3(x - w, y, f), Vec3(x + w, y + 3, f), 0.14, lattice, maxW: 1.6);
      _bar(canvas, Vec3(x + w, y, f), Vec3(x - w, y + 3, f), 0.14, lattice, maxW: 1.6);
    }
    _bar(canvas, Vec3(x - 3.2, 0, f), Vec3(x - 2.8, 48, f), 0.45, _tone(const Color(0xFFBCA180), depth));
    _bar(canvas, Vec3(x + 3.2, 0, f), Vec3(x + 2.8, 48, f), 0.45, _tone(const Color(0xFFEBD8BA), depth));
    // Corolle de lotus
    for (int i = -3; i <= 3; i++) {
      _poly(canvas, [
        Vec3(x + i * 0.75, 48, f), Vec3(x + i * 1.75, 55.6, f), Vec3(x + i * 1.0 + 0.6, 49.5, f),
      ], theme.lightsOn ? const Color(0xFFFFE3A0) : _tone(const Color(0xFFF0E0C2), depth));
    }
    _rect(canvas, x - 3.6, x + 3.6, 54.2, 57.4, f, _tone(const Color(0xFFC9AD86), depth));
    _archRow(canvas, x - 3.4, x + 3.4, 54.6, 56.8, 6, f - s * 0.05, depth, fill: 0.7);
    _bar(canvas, Vec3(x, 57.4, f), Vec3(x, 68.0, f), 0.24, lattice);
    _lamp(canvas, Vec3(x, 68.0, f), 0.45, Colors.redAccent);
    if (theme.lightsOn) {
      final hue = (elapsed * 24.0) % 360.0;
      final glow = HSVColor.fromAHSV(0.55, hue, 0.65, 1.0).toColor();
      _bar(canvas, Vec3(x, 2, f), Vec3(x, 47, f), 0.9, glow.withOpacity(0.30));
      _lamp(canvas, Vec3(x, 51, f), 0.8, glow);
    }
  }

  void _qasrElNilUltra(Canvas canvas, double x, double halfW, double depth) {
    _bridgeUltra(canvas, x: x, deckY: 6.2, halfW: halfW, rail: const Color(0xFF3F4A44), depth: depth, lamps: 6);
    if (depth > 190) return;
    final face = x - 2.4;
    // Arches métalliques sous le tablier
    for (int a = 0; a < 4; a++) {
      final z0 = -halfW + 2 * halfW * (a / 4);
      final z1 = -halfW + 2 * halfW * ((a + 1) / 4);
      final p0 = _at(face, 1.2, z0);
      final c = _at(face, 6.6, (z0 + z1) * 0.5);
      final p1 = _at(face, 1.2, z1);
      if (p0 != null && c != null && p1 != null) {
        _strokePaint
          ..color = _tone(const Color(0xFF6F8272), depth)
          ..strokeWidth = 2.4;
        canvas.drawPath(Path()..moveTo(p0.dx, p0.dy)..quadraticBezierTo(c.dx, c.dy, p1.dx, p1.dy), _strokePaint);
      }
      _bar(canvas, Vec3(face, 0, z0), Vec3(face, 5.0, z0), 1.0, _tone(const Color(0xFFC3AB85), depth));
    }
    // Lions de bronze : corps, crinière, pattes
    final bronze = _tone(const Color(0xFF6B5238), depth);
    final mane = _tone(const Color(0xFF4A3624), depth);
    for (final pz in [-_shoreZ + 0.4, _shoreZ - 0.4]) {
      final inward = pz < 0 ? 1.0 : -1.0;
      _cornice(canvas, x - 1.6, x + 1.6, 9.2, pz - 1.2, 1.0, const Color(0xFFD5BE98), depth);
      _bar(canvas, Vec3(face, 12.0, pz - inward * 1.4), Vec3(face, 12.6, pz + inward * 0.5), 1.5, bronze, maxW: 13.0);
      _bar(canvas, Vec3(face, 11.8, pz + inward * 0.6), Vec3(face, 11.6, pz + inward * 2.0), 0.45, bronze);
      _dot(canvas, Vec3(face - 0.05, 13.8, pz + inward * 0.8), 1.15, mane, maxR: 10.0);
      _dot(canvas, Vec3(face - 0.1, 13.8, pz + inward * 1.1), 0.7, bronze, maxR: 6.0);
    }
  }

  // ===========================================================================
  // LONDRES
  // ===========================================================================

  void _bigBenUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 210) return;
    const stone = Color(0xFFD6BE96);
    final wing = z - side * 0.12;
    final tower = z - side * 1.12;
    final belfry = z - side * 1.48;

    // Palais : deux rangs de fenêtres ogivales et tourelles
    _archRow(canvas, x - 17.6, x - 4.6, 2.2, 6.6, 8, wing, depth, pointed: true, fill: 0.5);
    _archRow(canvas, x - 17.6, x - 4.6, 8.0, 13.0, 8, wing, depth, pointed: true, fill: 0.5);
    _cornice(canvas, x - 18, x - 4, 15.0, wing, side, stone, depth);
    for (int i = 0; i <= 6; i++) {
      _spire(canvas, x - 18 + i * 2.3, 15.2, i.isEven ? 19.6 : 17.6, 0.45, wing, const Color(0xFFBFA479), depth);
    }
    // Fût
    for (double y = 6; y < 38; y += 7) {
      _archRow(canvas, x - 3.6, x + 3.6, y, y + 4.0, 3, tower, depth, pointed: true, fill: 0.32);
      _cornice(canvas, x - 4.5, x + 4.5, y + 5.4, tower, side, stone, depth);
    }
    // Cadran : anneau doré, douze index
    final dial = project(Vec3(x, 47.2, belfry));
    if (dial != null) {
      final r = (dial.scale * 2.9).clamp(4.0, 23.0).toDouble();
      _rect(canvas, x - 3.7, x + 3.7, 43.5, 50.9, belfry + side * 0.04, _tone(const Color(0xFF3B3222), depth));
      _fillPaint.color = theme.lightsOn ? const Color(0xFFFFF0B8) : _tone(const Color(0xFFFFF9E6), depth);
      canvas.drawCircle(dial.pt, r, _fillPaint);
      _strokePaint
        ..color = _tone(const Color(0xFFD4AF37), depth)
        ..strokeWidth = (r * 0.16).clamp(1.0, 3.0).toDouble();
      canvas.drawCircle(dial.pt, r * 1.08, _strokePaint);
      _strokePaint
        ..color = const Color(0xFF1E293B)
        ..strokeWidth = (r * 0.06).clamp(0.6, 1.4).toDouble();
      for (int i = 0; i < 12; i++) {
        final a = i * math.pi / 6;
        final dir = Offset(math.cos(a), math.sin(a));
        canvas.drawLine(dial.pt + dir * r * 0.72, dial.pt + dir * r * 0.90, _strokePaint);
      }
      // Aiguilles animées
      final minute = elapsed * 0.10 - math.pi / 2;
      final hour = elapsed * 0.10 / 12 - math.pi * 0.85;
      _strokePaint.strokeWidth = (r * 0.09).clamp(0.9, 2.0).toDouble();
      canvas.drawLine(dial.pt, dial.pt + Offset(math.cos(minute), math.sin(minute)) * r * 0.74, _strokePaint);
      _strokePaint.strokeWidth = (r * 0.13).clamp(1.1, 2.6).toDouble();
      canvas.drawLine(dial.pt, dial.pt + Offset(math.cos(hour), math.sin(hour)) * r * 0.48, _strokePaint);
    }
    // Abat-sons, pinacles d'angle et lucarnes dorées
    _archRow(canvas, x - 4.6, x + 4.6, 50.6, 52.4, 7, belfry, depth, pointed: true, fill: 0.6);
    _cornice(canvas, x - 5.1, x + 5.1, 52.5, belfry, side, const Color(0xFFD4AF37), depth);
    for (final dx in [-5.0, 5.0]) {
      _spire(canvas, x + dx, 52.8, 59.0, 0.65, belfry, const Color(0xFFD4AF37), depth);
    }
    _spire(canvas, x, 58.0, 69.0, 2.4, z - side * 0.4, const Color(0xFF41566A), depth);
    _lamp(canvas, Vec3(x, 58.6, belfry), 0.5, const Color(0xFF9CFFD0));
    _floodlight(canvas, x - 7, 13.0, 30.0, tower - side * 0.3);
  }

  void _londonEyeUltra(Canvas canvas, double x, double z, double depth) {
    final s = _bankSide(z);
    final f = z - s * 0.2;
    // Embarcadère, jambes en A et passerelle d'accès
    _rect(canvas, x - 12, x + 12, 0, 2.2, f, _tone(const Color(0xFF6C7884), depth));
    _archRow(canvas, x - 11.4, x + 11.4, 0.3, 1.8, 10, f - s * 0.05, depth, fill: 0.6);
    final steel = _tone(const Color(0xFFDDE4EA), depth);
    _bar(canvas, Vec3(x - 10.5, 2.2, f), Vec3(x - 0.9, 27, f), 0.32, steel);
    _bar(canvas, Vec3(x + 10.5, 2.2, f), Vec3(x + 0.9, 27, f), 0.32, steel);
    _bar(canvas, Vec3(x - 20, 0.5, f), Vec3(x - 1.0, 27, f), 0.09, steel.withOpacity(0.7), maxW: 1.2);
    _bar(canvas, Vec3(x + 20, 0.5, f), Vec3(x + 1.0, 27, f), 0.09, steel.withOpacity(0.7), maxW: 1.2);
    _dot(canvas, Vec3(x, 27, f), 1.2, _tone(const Color(0xFF8B98A5), depth), maxR: 9.0);
    _dot(canvas, Vec3(x, 27, f), 0.6, _tone(const Color(0xFFF4F7FA), depth), maxR: 5.0);

    final hub = project(Vec3(x, 27, z));
    final rimTop = _at(x, 49.5, z);
    if (hub == null || rimTop == null) return;
    final radius = (hub.pt.dy - rimTop.dy).abs().clamp(14.0, 145.0).toDouble();
    // Treillis entre les deux jantes
    _strokePaint
      ..color = _tone(const Color(0xFFECEFF1), depth).withOpacity(0.6)
      ..strokeWidth = 0.8;
    const n = 48;
    for (int i = 0; i < n; i++) {
      final a = i * math.pi * 2 / n + elapsed * 0.14;
      final b = (i + 1) * math.pi * 2 / n + elapsed * 0.14;
      final outer = hub.pt + Offset(math.cos(a) * radius * 0.89, math.sin(a) * radius);
      final inner = hub.pt + Offset(math.cos(b) * radius * 0.81, math.sin(b) * radius * 0.91);
      canvas.drawLine(outer, inner, _strokePaint);
    }
    if (theme.lightsOn) {
      _strokePaint
        ..color = const Color(0xFF40C4FF).withOpacity(0.22)
        ..strokeWidth = (hub.scale * 1.3).clamp(5.0, 14.0).toDouble();
      canvas.drawOval(Rect.fromCenter(center: hub.pt, width: radius * 1.78, height: radius * 2), _strokePaint);
    }
  }

  void _shardUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 220) return;
    final apex = Vec3(x, 76, z + side * 7);
    // Lignes de planchers sur la face principale
    final floors = depth < 130 ? 22 : 12;
    for (int i = 1; i < floors; i++) {
      final t = i / floors;
      final l = Vec3(x - 9.2 + 8.1 * t, 74 * t, z + side * 7 * t);
      final r = Vec3(x + 9.2 - 7.9 * t, 72 * t, z + side * 7 * t);
      _bar(canvas, l, r, 0.09, Colors.white.withOpacity(0.24), maxW: 1.1);
      if (theme.lightsOn && i % 3 == 0) {
        _bar(canvas, Vec3(l.x + 1, l.y, l.z), Vec3(r.x - 1, r.y, r.z), 0.4,
            const Color(0xFFFFE3A8).withOpacity(0.65), maxW: 2.4);
      }
    }
    // Éclats de verre inachevés au sommet
    for (final sp in const [
      [-1.6, 79.0],
      [0.2, 83.0],
      [1.8, 78.0],
    ]) {
      _poly(canvas, [
        Vec3(x + sp[0] - 0.7, 70, apex.z - side * 0.1), Vec3(x + sp[0], sp[1], apex.z - side * 0.1),
        Vec3(x + sp[0] + 0.7, 70, apex.z - side * 0.1),
      ], _tone(const Color(0xFFBCE2F5), depth).withOpacity(0.75));
    }
    // Reflet solaire
    _poly(canvas, [Vec3(x - 5.5, 0, z - side * 0.05), Vec3(x - 2.5, 0, z - side * 0.05), apex],
        Colors.white.withOpacity(theme.isNight ? 0.05 : 0.20));
    _lamp(canvas, Vec3(x, 82, apex.z), 0.5, const Color(0xFFB3E5FC));
  }

  void _towerBridgeUltra(Canvas canvas, double x, double depth) {
    final halfW = _shoreZ + 2.0;
    if (depth <= 200) {
      final towerZ = _shoreZ * 0.48;
      const stone = Color(0xFFE6D7BC);
      for (final tz in [-towerZ, towerZ]) {
        final face = x - 2.75;
        // Arche routière et fenêtres de façade
        _poly(canvas, [
          Vec3(face, 6.2, tz - 1.3), Vec3(face, 6.2, tz + 1.3), Vec3(face, 8.6, tz + 1.3),
          Vec3(face, 9.6, tz), Vec3(face, 8.6, tz - 1.3),
        ], _tone(const Color(0xFF232C35), depth));
        for (final y in [11.0, 14.6, 18.2]) {
          for (final dz in [-1.5, 1.5]) {
            _bar(canvas, Vec3(face, y, tz + dz), Vec3(face, y + 1.8, tz + dz), 0.34, _glass(depth, y.toInt()));
          }
        }
        for (final y in [10.2, 17.4, 23.6]) {
          _bar(canvas, Vec3(face, y, tz - 2.5), Vec3(face, y, tz + 2.5), 0.28, _tone(stone, depth));
        }
        // Quatre tourelles d'angle à poivrières
        for (final dz in [-2.5, 2.5]) {
          _bar(canvas, Vec3(face, 5.5, tz + dz), Vec3(face, 26.4, tz + dz), 0.75, _tone(stone, depth, 0.94));
          _poly(canvas, [
            Vec3(face, 26.4, tz + dz - 0.75), Vec3(face, 30.4, tz + dz), Vec3(face, 26.4, tz + dz + 0.75),
          ], _tone(const Color(0xFF4C6072), depth));
          _bar(canvas, Vec3(face, 30.4, tz + dz), Vec3(face, 31.8, tz + dz), 0.12,
              _tone(const Color(0xFFD4AF37), depth));
        }
        _bar(canvas, Vec3(x, 32.0, tz), Vec3(x, 34.4, tz), 0.16, _tone(const Color(0xFFD4AF37), depth));
        _lamp(canvas, Vec3(face, 27.2, tz), 0.35);
        _lamp(canvas, Vec3(face, 7.6, tz), 0.4);
      }
      // Guirlandes lumineuses sur les passerelles
      for (int i = 0; i <= 14; i++) {
        _lamp(canvas, Vec3(x - 1.5, 23.4, -towerZ + 2 * towerZ * (i / 14)), 0.18);
      }
    }
    _bridgeUltra(canvas, x: x, deckY: 6.2, halfW: halfW, rail: const Color(0xFF2874A6), depth: depth, lamps: 4);
  }

  void _westminsterUltra(Canvas canvas, double x, double halfW, double depth) {
    if (depth <= 190) {
      final face = x - 1.75;
      for (int i = 1; i < 18; i++) {
        final z = -halfW + 2 * halfW * (i / 18);
        final t = ((i % 6) / 6.0 - 0.5).abs() * 2;
        _bar(canvas, Vec3(face, 4.8, z), Vec3(face, 3.2 - (t * 2.0), z), 0.14,
            _tone(const Color(0xFF2E8A66), depth), maxW: 1.8);
      }
      for (int a = 1; a < 3; a++) {
        final z = -halfW + 2 * halfW * (a / 3);
        _bar(canvas, Vec3(face, 0, z), Vec3(face, 5.9, z), 1.4, _tone(const Color(0xFFC7BBA2), depth), maxW: 14.0);
        _dot(canvas, Vec3(face - 0.1, 4.6, z), 0.55, _tone(const Color(0xFFD4AF37), depth));
      }
    }
    _bridgeUltra(canvas, x: x, deckY: 5.9, halfW: halfW, rail: const Color(0xFF1F6B4E), depth: depth, lamps: 5);
  }

  // ===========================================================================
  // ISTANBUL
  // ===========================================================================

  void _hagiaSophiaUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 230) return;
    final f = z - side * 0.12;
    const rose = Color(0xFFD9B29C);
    const lead = Color(0xFF7B8794);
    final dark = _tone(const Color(0xFF6E4A3E), depth);

    // Contreforts, fenêtres en rangées et porche
    for (final dx in [-11.0, -5.0, 5.0, 11.0]) {
      _rect(canvas, x + dx - 1.0, x + dx + 1.0, 0, 13.0, f, _tone(const Color(0xFFC9977F), depth));
      _poly(canvas, [Vec3(x + dx - 1.0, 13, f), Vec3(x + dx, 15.4, f), Vec3(x + dx + 1.0, 13, f)],
          _tone(lead, depth));
    }
    _archRow(canvas, x - 9.8, x - 6.2, 7.0, 11.4, 3, f, depth);
    _archRow(canvas, x + 6.2, x + 9.8, 7.0, 11.4, 3, f, depth);
    _archRow(canvas, x - 3.8, x + 3.8, 7.6, 12.6, 3, f - side * 0.05, depth, fill: 0.75);
    for (final dx in [-2.6, 0.0, 2.6]) {
      _archWindow(canvas, x + dx, 0, 5.4, 1.0, f - side * 0.05, dark);
      _lamp(canvas, Vec3(x + dx, 3.4, f - side * 0.1), 0.22);
    }
    _cornice(canvas, x - 15, x + 15, 16.0, f, side, rose, depth);

    // Demi-coupoles latérales, tambour ajouré, grande coupole
    for (final dx in [-9.0, 9.0]) {
      _dome(canvas, x: x + dx, y: 16.2, z: z + side * 3, radius: 5.2, height: 5.4, color: lead, ribs: 4);
    }
    _rect(canvas, x - 8.4, x + 8.4, 16.2, 19.6, z + side * 6, _tone(const Color(0xFFCDA28D), depth));
    _archRow(canvas, x - 8.2, x + 8.2, 16.7, 19.1, 14, z + side * 5.9, depth, fill: 0.55);
    _dome(canvas, x: x, y: 19.6, z: z + side * 6, radius: 8.8, height: 10.0, color: lead, ribs: 9);

    // Minarets : fût, balcon (şerefe) et flèche de plomb
    for (final dx in [-15.5, -12.5, 12.5, 15.5]) {
      final mz = dx.abs() > 14 ? f : z + side * 12;
      final mx = x + dx;
      _bar(canvas, Vec3(mx, 0, mz), Vec3(mx, 37, mz), 0.95, _tone(const Color(0xFFEAD9C9), depth), maxW: 7.5);
      _bar(canvas, Vec3(mx - 0.25, 1, mz), Vec3(mx - 0.25, 36, mz), 0.14, _tone(const Color(0xFFB99E8C), depth),
          maxW: 1.6);
      for (final y in [24.0, 31.5]) {
        _rect(canvas, mx - 1.15, mx + 1.15, y, y + 0.9, mz - side * 0.05, _tone(const Color(0xFFC7AC98), depth));
        _lamp(canvas, Vec3(mx, y + 1.1, mz - side * 0.1), 0.3);
      }
      _spire(canvas, mx, 37.0, 45.0, 0.75, mz - side * 0.05, const Color(0xFF66727F), depth);
    }
    _floodlight(canvas, x, 17.0, 24.0, f - side * 0.25);
  }

  void _galataUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 210) return;
    final f = z - side * 0.12;
    const stone = Color(0xFFB5AA98);
    for (double y = 2; y < 31; y += 1.9) {
      _bar(canvas, Vec3(x - 4.2, y, f), Vec3(x + 4.2, y, f), 0.06, Colors.black.withOpacity(0.16), maxW: 0.9);
    }
    for (double y = 8; y < 27; y += 6.4) {
      _archRow(canvas, x - 3.4, x + 3.4, y, y + 2.8, 3, f - side * 0.05, depth, fill: 0.34);
    }
    _archWindow(canvas, x, 0, 5.0, 1.2, f - side * 0.05, _tone(const Color(0xFF453A2E), depth));
    _cornice(canvas, x - 4.2, x + 4.2, 30.0, f, side, stone, depth);
    _archRow(canvas, x - 4.0, x + 4.0, 30.6, 33.4, 7, f - side * 0.05, depth, fill: 0.62);
    // Galerie à balustrade, puis baies du sommet
    final gallery = z - side * 0.45;
    _cornice(canvas, x - 4.9, x + 4.9, 34.0, gallery, side, stone, depth);
    for (int i = 0; i <= 12; i++) {
      final px = x - 4.9 + i * 0.817;
      _bar(canvas, Vec3(px, 34.3, gallery), Vec3(px, 35.4, gallery), 0.08, _tone(const Color(0xFF5B5348), depth),
          maxW: 1.0);
    }
    _bar(canvas, Vec3(x - 4.9, 35.4, gallery), Vec3(x + 4.9, 35.4, gallery), 0.12,
        _tone(const Color(0xFF5B5348), depth), maxW: 1.4);
    _archRow(canvas, x - 4.4, x + 4.4, 35.4, 37.3, 8, gallery, depth, fill: 0.6);
    _spire(canvas, x, 37.6, 51.0, 4.8, f - side * 0.1, const Color(0xFF4A5764), depth);
    _dot(canvas, Vec3(x, 52.4, f - side * 0.15), 0.45, _tone(const Color(0xFFE8B84A), depth));
    _floodlight(canvas, x, 4.8, 34.0, f - side * 0.2);
  }

  void _maidensTowerUltra(Canvas canvas, double x, double z, double depth) {
    if (depth > 200) return;
    final s = _bankSide(z);
    // Écume et enrochements
    for (int i = 0; i < 11; i++) {
      final px = x - 5.6 + i * 1.12;
      final zz = z - s * 3.2;
      final swell = math.sin(elapsed * 2.4 + i) * 0.2;
      _dot(canvas, Vec3(px, 0.15 + swell, zz), 0.45, Colors.white.withOpacity(0.55));
      _dot(canvas, Vec3(px, 0.55, zz), 0.55, _tone(const Color(0xFF746C61), depth));
    }
    _archRow(canvas, x - 3.2, x + 3.2, 2.2, 5.6, 5, z - s * 2.08, depth, fill: 0.55);
    _cornice(canvas, x - 3.5, x + 3.5, 7.5, z - s * 2.05, s, const Color(0xFFF3EFE6), depth);
    final f = z - s * 1.58;
    _archRow(canvas, x - 1.3, x + 1.3, 9.0, 11.6, 2, f, depth, fill: 0.5);
    _cornice(canvas, x - 1.9, x + 1.9, 13.0, f, s, const Color(0xFFFDFBF7), depth);
    _archRow(canvas, x - 1.4, x + 1.4, 13.6, 16.0, 3, f - s * 0.05, depth, fill: 0.65);
    _dome(canvas, x: x, y: 16.5, z: z, radius: 1.8, height: 2.6, color: const Color(0xFF8F5A4E), ribs: 3, onion: true);
    // Mât et drapeau
    _bar(canvas, Vec3(x, 19.8, z), Vec3(x, 24.0, z), 0.12, _tone(const Color(0xFFD8D8D8), depth));
    final wave = math.sin(elapsed * 3.2) * 0.35;
    _poly(canvas, [
      Vec3(x, 24.0, z), Vec3(x + 2.8, 23.6 + wave, z), Vec3(x + 2.8, 22.0 + wave, z), Vec3(x, 22.4, z),
    ], _tone(const Color(0xFFE30A17), depth));
    _floodlight(canvas, x, 3.6, 16.0, z - s * 2.2);
  }

  void _bosphorusUltra(Canvas canvas, double x, double halfW, double depth) {
    if (depth <= 200) {
      final face = x - 1.9;
      final pylonZ = _shoreZ + 1.0;
      final steel = _tone(const Color(0xFFE0E5EC), depth);
      for (final tz in [-pylonZ, pylonZ]) {
        _bar(canvas, Vec3(face, 0, tz - 1.4), Vec3(face, 36, tz - 0.8), 0.75, steel);
        _bar(canvas, Vec3(face, 0, tz + 1.4), Vec3(face, 36, tz + 0.8), 0.75, steel);
        for (final y in [18.0, 28.0, 34.5]) {
          _bar(canvas, Vec3(face, y, tz - 1.1), Vec3(face, y, tz + 1.1), 1.0, steel, maxW: 10.0);
        }
        _lamp(canvas, Vec3(face, 37.0, tz), 0.4, Colors.redAccent);
      }
      // Suspentes du câble principal au tablier
      for (int i = 1; i < 16; i++) {
        final t = i / 16;
        final z = -pylonZ + 2 * pylonZ * t;
        final u = 1 - t;
        final cableY = u * u * 35.5 + 2 * u * t * 12.5 + t * t * 35.5;
        final color = theme.lightsOn
            ? HSVColor.fromAHSV(0.8, 190.0 + 100.0 * (0.5 + 0.5 * math.sin(elapsed * 1.6 + i * 0.45)), 0.7, 1.0)
                .toColor()
            : _tone(const Color(0xFF9AA8B4), depth);
        _bar(canvas, Vec3(face, cableY, z), Vec3(face, 9.8, z), 0.08, color, maxW: 1.4);
      }
    }
    _bridgeUltra(canvas, x: x, deckY: 9.8, halfW: halfW, rail: const Color(0xFF90A4AE), depth: depth, lamps: 4);
  }

  void _galataBridgeUltra(Canvas canvas, double x, double halfW, double depth) {
    _bridgeUltra(canvas, x: x, deckY: 5.4, halfW: halfW, rail: const Color(0xFF6B7F8F), depth: depth, lamps: 6);
    if (depth > 180) return;
    final face = x - 1.75;
    // Niveau inférieur : restaurants éclairés entre les piles
    for (int i = 0; i < 12; i++) {
      final z0 = -halfW + 2 * halfW * (i / 12);
      final z1 = -halfW + 2 * halfW * ((i + 1) / 12);
      final gap = (z1 - z0) * 0.14;
      _poly(canvas, [
        Vec3(face, 1.8, z0 + gap), Vec3(face, 1.8, z1 - gap), Vec3(face, 3.7, z1 - gap), Vec3(face, 3.7, z0 + gap),
      ], _glass(depth, i));
      _bar(canvas, Vec3(face, 3.8, z0 + gap), Vec3(face, 3.8, z1 - gap), 0.4,
          _tone(i.isEven ? const Color(0xFFC62828) : const Color(0xFFF4F1EA), depth));
      _bar(canvas, Vec3(face, 0, z0), Vec3(face, 4.0, z0), 0.6, _tone(const Color(0xFF4B5D6B), depth));
    }
    // Pêcheurs et leurs cannes
    for (int i = 1; i < 10; i++) {
      final z = -halfW + 2 * halfW * (i / 10) + 0.7;
      _figure(canvas, face - 0.6, 6.4, z, 1.7, i.isEven ? const Color(0xFF37474F) : const Color(0xFF8D3B2E), depth);
      _bar(canvas, Vec3(face - 0.6, 7.4, z), Vec3(face - 3.4, 9.0, z), 0.05, _tone(const Color(0xFF2B2B2B), depth),
          maxW: 0.9);
      _bar(canvas, Vec3(face - 3.4, 9.0, z), Vec3(face - 3.6, 2.0, z), 0.02, Colors.white.withOpacity(0.35),
          minW: 0.5, maxW: 0.7);
    }
  }

  // ===========================================================================
  // BUDAPEST
  // ===========================================================================

  /// Parlement entièrement redessiné, façade tournée vers le Danube.
  void _parliamentUltra(Canvas canvas, double x, double z, double depth) {
    final s = _bankSide(z);
    final f = z - s * 4.0;
    const stone = Color(0xFFF0E4CE);
    const roof = Color(0xFF8E342C);

    // Soubassement, deux étages de baies gothiques
    _rect(canvas, x - 22, x + 22, 0, 16, f, _tone(stone, depth));
    _archRow(canvas, x - 21.6, x + 21.6, 0.6, 4.4, 22, f - s * 0.05, depth, fill: 0.55);
    _cornice(canvas, x - 22, x + 22, 5.2, f, s, stone, depth);
    _archRow(canvas, x - 21.6, x + 21.6, 6.4, 13.6, 28, f - s * 0.05, depth, pointed: true, fill: 0.5);
    _cornice(canvas, x - 22, x + 22, 16.0, f, s, stone, depth);
    // Toitures rouges et forêt de pinacles
    _poly(canvas, [Vec3(x - 22, 16.2, f), Vec3(x + 22, 16.2, f), Vec3(x + 19, 21.0, z), Vec3(x - 19, 21.0, z)],
        _tone(roof, depth));
    for (int i = 0; i <= 22; i++) {
      final px = x - 22 + i * 2.0;
      _bar(canvas, Vec3(px, 0, f - s * 0.1), Vec3(px, 16, f - s * 0.1), 0.26, _tone(const Color(0xFFD6C6A8), depth),
          maxW: 2.2);
      _spire(canvas, px, 16.2, i % 3 == 0 ? 21.0 : 19.0, 0.36, f - s * 0.1, const Color(0xFFE6D8BC), depth);
    }
    // Deux tours à flèche au centre des ailes
    for (final tx in [x - 13.0, x + 13.0]) {
      _rect(canvas, tx - 2.2, tx + 2.2, 16, 25, f - s * 0.15, _tone(stone, depth));
      _archRow(canvas, tx - 1.9, tx + 1.9, 17.6, 23.4, 2, f - s * 0.2, depth, pointed: true);
      _cornice(canvas, tx - 2.2, tx + 2.2, 25.0, f - s * 0.15, s, stone, depth);
      _spire(canvas, tx, 25.2, 36.0, 2.2, f - s * 0.15, roof, depth);
    }
    // Avant-corps central, tambour et coupole nervurée
    _rect(canvas, x - 7, x + 7, 0, 19, f - s * 0.25, _tone(const Color(0xFFF6EBD6), depth));
    _archRow(canvas, x - 6.4, x + 6.4, 0.4, 5.0, 5, f - s * 0.3, depth, fill: 0.7);
    _archRow(canvas, x - 6.4, x + 6.4, 7.0, 16.6, 5, f - s * 0.3, depth, pointed: true, fill: 0.62);
    _cornice(canvas, x - 7, x + 7, 19.0, f - s * 0.25, s, stone, depth);
    for (final dx in [-6.6, 6.6]) {
      _spire(canvas, x + dx, 19.2, 27.0, 0.9, f - s * 0.3, const Color(0xFFE6D8BC), depth);
    }
    _rect(canvas, x - 5.4, x + 5.4, 19.2, 25.4, z, _tone(stone, depth));
    _archRow(canvas, x - 5.2, x + 5.2, 20.0, 24.6, 8, z - s * 0.1, depth, pointed: true, fill: 0.55);
    for (int i = 0; i <= 8; i++) {
      _spire(canvas, x - 5.4 + i * 1.35, 25.4, 28.6, 0.3, z - s * 0.15, const Color(0xFFE6D8BC), depth,
          finial: false);
    }
    _dome(canvas, x: x, y: 25.4, z: z, radius: 5.0, height: 11.0, color: roof, ribs: 7);
    _spire(canvas, x, 36.4, 44.0, 0.9, z - s * 0.1, const Color(0xFFFFD166), depth);
    _floodlight(canvas, x, 22.0, 26.0, f - s * 0.4, const Color(0xFFFFCF6B));
  }

  void _chainBridgeUltra(Canvas canvas, double x, double halfW, double depth) {
    if (depth <= 200) {
      final face = x - 2.0;
      final pylonZ = _shoreZ * 0.58;
      const stone = Color(0xFFD6C7AE);
      for (final pz in [-pylonZ, pylonZ]) {
        // Passage en plein cintre et couronnement
        _poly(canvas, [
          Vec3(face, 6.5, pz - 0.85), Vec3(face, 6.5, pz + 0.85), Vec3(face, 13.6, pz + 0.85),
          Vec3(face, 15.2, pz + 0.45), Vec3(face, 15.8, pz), Vec3(face, 15.2, pz - 0.45), Vec3(face, 13.6, pz - 0.85),
        ], _tone(const Color(0xFF46403A), depth));
        for (final y in [6.4, 16.8, 20.5]) {
          _bar(canvas, Vec3(face, y, pz - 1.9), Vec3(face, y, pz + 1.9), 0.65, _tone(stone, depth, 1.14));
        }
        _dot(canvas, Vec3(face - 0.1, 18.6, pz), 0.6, _tone(const Color(0xFFB04A3A), depth));
        _lamp(canvas, Vec3(face, 21.6, pz), 0.4);
      }
      // Chaînes latérales, suspentes et ampoules
      for (final dir in [-1.0, 1.0]) {
        _bar(canvas, Vec3(face, 19.5, dir * pylonZ), Vec3(face, 7.0, dir * halfW), 0.24,
            _tone(const Color(0xFF2B3542), depth));
      }
      for (int i = 1; i < 14; i++) {
        final t = i / 14;
        final z = -pylonZ + 2 * pylonZ * t;
        final u = 1 - t;
        final chainY = u * u * 19.5 + 2 * u * t * 7.2 + t * t * 19.5;
        _bar(canvas, Vec3(face, chainY, z), Vec3(face, 6.5, z), 0.08, _tone(const Color(0xFF4B5866), depth),
            maxW: 1.2);
        _lamp(canvas, Vec3(face, chainY, z), 0.2, const Color(0xFFFFE3A0));
      }
      // Lions de pierre aux deux têtes du pont
      for (final pz in [-_shoreZ + 0.6, _shoreZ - 0.6]) {
        final inward = pz < 0 ? 1.0 : -1.0;
        _rect(canvas, x - 2.6, x - 1.4, 0, 7.2, pz, _tone(stone, depth));
        _bar(canvas, Vec3(face, 8.0, pz - inward * 1.0), Vec3(face, 8.2, pz + inward * 0.8), 1.2,
            _tone(const Color(0xFFC3B49A), depth), maxW: 11.0);
        _dot(canvas, Vec3(face - 0.05, 9.0, pz + inward * 1.0), 0.85, _tone(const Color(0xFFB4A48A), depth));
      }
    }
    _bridgeUltra(canvas, x: x, deckY: 6.5, halfW: halfW, rail: const Color(0xFF3E4A59), depth: depth, lamps: 3);
  }

  // ===========================================================================
  // PHNOM PENH
  // ===========================================================================

  /// Vihara khmère : colonnade, toits étagés aux pointes recourbées, flèche annelée.
  void _pagodaUltra(Canvas canvas, double x, double z, double depth) {
    final s = _bankSide(z);
    final f = z - s * 4.5;
    const gold = Color(0xFFFFC62E);
    const red = Color(0xFFB73A22);
    final goldTone = _tone(gold, depth);
    final wall = _tone(const Color(0xFFFAF3E3), depth);

    // Terrasse, escalier, murs et portes
    _rect(canvas, x - 11, x + 11, 0, 2.0, f - s * 0.3, _tone(const Color(0xFFD9C8A8), depth));
    for (int i = 0; i < 4; i++) {
      _rect(canvas, x - 2.6 + i * 0.3, x + 2.6 - i * 0.3, i * 0.5, i * 0.5 + 0.35, f - s * 0.4,
          _tone(const Color(0xFFBFAE8E), depth));
    }
    _rect(canvas, x - 8.5, x + 8.5, 2.0, 10, f, wall);
    for (final dx in [-6.2, -3.1, 0.0, 3.1, 6.2]) {
      _archWindow(canvas, x + dx, 2.0, dx == 0 ? 8.4 : 7.4, 0.95, f - s * 0.05,
          dx == 0 ? _tone(const Color(0xFF6E1F12), depth) : _glass(depth, dx.toInt()), pointed: true);
      _spire(canvas, x + dx, dx == 0 ? 8.4 : 7.4, dx == 0 ? 10.4 : 9.2, 1.1, f - s * 0.08, gold, depth,
          finial: false);
    }
    // Colonnade
    for (int i = 0; i <= 8; i++) {
      final px = x - 9.2 + i * 2.3;
      _bar(canvas, Vec3(px, 2.0, f - s * 0.6), Vec3(px, 10.0, f - s * 0.6), 0.42, _tone(const Color(0xFFFFF8EA), depth));
      _dot(canvas, Vec3(px, 10.0, f - s * 0.65), 0.38, goldTone);
    }

    // Trois toits superposés, bordés d'or, avec chofas aux angles
    for (final tier in const [
      [10.0, 13.8, 11.0],
      [12.6, 16.6, 8.0],
      [15.4, 19.8, 5.2],
    ]) {
      final y0 = tier[0];
      final y1 = tier[1];
      final w = tier[2];
      final zz = f - s * 0.7;
      final l = _at(x - w, y0, zz);
      final r = _at(x + w, y0, zz);
      final tl = _at(x - w * 0.5, y1, zz);
      final tr = _at(x + w * 0.5, y1, zz);
      final cl = _at(x - w * 0.62, y0 + 0.5, zz);
      final cr = _at(x + w * 0.62, y0 + 0.5, zz);
      if (l == null || r == null || tl == null || tr == null || cl == null || cr == null) continue;
      final path = Path()
        ..moveTo(l.dx, l.dy)
        ..quadraticBezierTo(cl.dx, cl.dy, tl.dx, tl.dy)
        ..lineTo(tr.dx, tr.dy)
        ..quadraticBezierTo(cr.dx, cr.dy, r.dx, r.dy)
        ..close();
      _fillPaint.color = _tone(red, depth);
      canvas.drawPath(path, _fillPaint);
      _strokePaint
        ..color = goldTone
        ..strokeWidth = 1.8;
      canvas.drawPath(path, _strokePaint);
      _bar(canvas, Vec3(x - w * 0.72, y0 + 1.1, zz), Vec3(x + w * 0.72, y0 + 1.1, zz), 0.22,
          _tone(const Color(0xFF2F7D5A), depth));
      for (final dir in [-1.0, 1.0]) {
        _bar(canvas, Vec3(x + dir * w, y0, zz), Vec3(x + dir * (w + 1.1), y0 + 1.2, zz), 0.24, goldTone);
        _bar(canvas, Vec3(x + dir * (w + 1.1), y0 + 1.2, zz), Vec3(x + dir * (w + 0.8), y0 + 2.6, zz), 0.14,
            goldTone);
        _bar(canvas, Vec3(x + dir * w * 0.5, y1, zz), Vec3(x + dir * w * 0.62, y1 + 1.7, zz), 0.18, goldTone);
      }
    }
    // Flèche annelée
    final top = f - s * 0.75;
    for (int i = 0; i < 6; i++) {
      final w = 2.2 - i * 0.32;
      final y = 19.8 + i * 1.15;
      _poly(canvas, [
        Vec3(x - w, y, top), Vec3(x + w, y, top), Vec3(x + w * 0.6, y + 1.0, top), Vec3(x - w * 0.6, y + 1.0, top),
      ], i.isEven ? goldTone : _tone(const Color(0xFFE09A18), depth));
    }
    _spire(canvas, x, 26.7, 32.0, 0.4, top, gold, depth);
    _lamp(canvas, Vec3(x, 32.4, top), 0.4);
    _floodlight(canvas, x, 11.0, 18.0, f - s * 0.9);
  }

  // ===========================================================================
  // DELFT
  // ===========================================================================

  void _windmillUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 200) return;
    const baseY = 1.35;
    final f = z - side * 0.12;
    // Appareillage de briques suivant le fruit de la tour
    for (double y = 1.2; y < 19.0; y += 1.4) {
      final w = 4.8 - 2.2 * (y / 19.5);
      _bar(canvas, Vec3(x - w, baseY + y, f), Vec3(x + w, baseY + y, f), 0.07, Colors.black.withOpacity(0.18),
          maxW: 0.9);
    }
    _archWindow(canvas, x, baseY, baseY + 4.2, 1.1, f - side * 0.05, _tone(const Color(0xFF2E4A36), depth));
    for (final w in const [
      [-1.6, 9.6],
      [1.6, 9.6],
      [0.0, 14.0],
    ]) {
      _rect(canvas, x + w[0] - 0.6, x + w[0] + 0.6, baseY + w[1], baseY + w[1] + 1.6, f - side * 0.06,
          _tone(const Color(0xFFF4EFE4), depth));
      _rect(canvas, x + w[0] - 0.4, x + w[0] + 0.4, baseY + w[1] + 0.2, baseY + w[1] + 1.4, f - side * 0.09,
          _glass(depth, w[1].toInt()));
    }
    // Garde-corps et contrefiches de la galerie
    final rail = z - side * 2.6;
    final wood = _tone(const Color(0xFFEDE6D8), depth);
    _bar(canvas, Vec3(x - 5.2, baseY + 9.0, rail), Vec3(x + 5.2, baseY + 9.0, rail), 0.14, wood, maxW: 1.6);
    for (int i = 0; i <= 10; i++) {
      final px = x - 5.2 + i * 1.04;
      _bar(canvas, Vec3(px, baseY + 7.9, rail), Vec3(px, baseY + 9.0, rail), 0.09, wood, maxW: 1.0);
    }
    for (final dx in [-4.4, -2.2, 2.2, 4.4]) {
      _bar(canvas, Vec3(x + dx, baseY + 7.2, rail), Vec3(x + dx * 0.75, baseY + 4.6, f), 0.18,
          _tone(const Color(0xFF6B4B38), depth));
    }
    // Traverses des ailes, calées sur la rotation
    final hub = project(Vec3(x, baseY + 20.6, z - side * 2.8));
    if (hub != null) {
      final bladeLen = (hub.scale * 13.5).clamp(14.0, 92.0).toDouble();
      final angle = elapsed * 0.55 + x * 0.05;
      final sailW = (bladeLen * 0.16).clamp(2.5, 13.0).toDouble();
      _strokePaint
        ..color = _tone(const Color(0xFF6D5347), depth)
        ..strokeWidth = (bladeLen * 0.012).clamp(0.6, 1.4).toDouble()
        ..strokeCap = StrokeCap.butt;
      for (int i = 0; i < 4; i++) {
        final a = angle + i * math.pi * 0.5;
        final along = Offset(math.cos(a), math.sin(a));
        final across = Offset(-math.sin(a), math.cos(a));
        for (int k = 0; k <= 7; k++) {
          final p = hub.pt + along * bladeLen * (0.22 + 0.78 * k / 7);
          canvas.drawLine(p, p + across * sailW, _strokePaint);
        }
        final start = hub.pt + along * bladeLen * 0.22 + across * sailW * 0.5;
        canvas.drawLine(start, hub.pt + along * bladeLen + across * sailW * 0.5, _strokePaint);
        canvas.drawLine(start + across * sailW * 0.5, hub.pt + along * bladeLen + across * sailW, _strokePaint);
      }
      _fillPaint.color = _tone(const Color(0xFFD9A93E), depth);
      canvas.drawCircle(hub.pt, (bladeLen * 0.035).clamp(1.2, 3.0).toDouble(), _fillPaint);
    }
    _floodlight(canvas, x, 5.0, 20.0, f - side * 0.2);
  }

  void _nieuweKerkUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 220) return;
    const baseY = 1.35;
    const stone = Color(0xFFD5C4AB);
    final nave = z - side * 5.12;
    final tower = z - side * 4.35;

    // Nef : contreforts, grandes verrières, toiture à forte pente
    for (final dx in [-11.6, -7.6, 7.6, 11.6]) {
      _archWindow(canvas, x + dx, baseY + 2.4, baseY + 11.4, 1.3, nave, _glass(depth, dx.toInt()), pointed: true);
    }
    for (final dx in [-13.8, -9.6, -5.6, 5.6, 9.6, 13.8]) {
      _bar(canvas, Vec3(x + dx, baseY, nave), Vec3(x + dx, baseY + 13.0, nave), 0.6,
          _tone(const Color(0xFF80492F), depth));
    }
    _poly(canvas, [
      Vec3(x - 14, baseY + 13.5, z - side * 5), Vec3(x + 14, baseY + 13.5, z - side * 5),
      Vec3(x + 12, baseY + 19.0, z), Vec3(x - 12, baseY + 19.0, z),
    ], _tone(const Color(0xFF47545F), depth));

    // Tour : portail, baies, horloge
    _rect(canvas, x - 4.4, x + 4.4, baseY, baseY + 28.0, tower, _tone(const Color(0xFF9C6047), depth));
    _archWindow(canvas, x, baseY, baseY + 7.0, 1.9, tower - side * 0.05, _tone(stone, depth), pointed: true);
    _archWindow(canvas, x, baseY, baseY + 6.0, 1.35, tower - side * 0.08, _tone(const Color(0xFF3A2A20), depth),
        pointed: true);
    for (final dx in [-1.7, 1.7]) {
      _archWindow(canvas, x + dx, baseY + 10.0, baseY + 18.6, 0.9, tower - side * 0.05, _glass(depth, 1),
          pointed: true);
    }
    for (final y in [8.6, 19.8, 28.0]) {
      _cornice(canvas, x - 4.4, x + 4.4, baseY + y, tower, side, stone, depth);
    }
    final clock = Vec3(x, baseY + 23.8, tower - side * 0.1);
    _dot(canvas, clock, 2.0, _tone(const Color(0xFF223A5E), depth), maxR: 15.0);
    _dot(canvas, Vec3(x, baseY + 23.8, tower - side * 0.14), 1.6,
        theme.lightsOn ? const Color(0xFFFFF0B8) : _tone(const Color(0xFFF8F1DE), depth), maxR: 12.0);
    _bar(canvas, clock, Vec3(x, baseY + 25.1, tower - side * 0.18), 0.18, const Color(0xFF1E293B), maxW: 1.8);
    _bar(canvas, clock, Vec3(x + 0.9, baseY + 23.4, tower - side * 0.18), 0.22, const Color(0xFF1E293B), maxW: 2.0);

    // Lanterne ajourée, pinacles et flèche
    final lantern = z - side * 2.92;
    _archRow(canvas, x - 2.8, x + 2.8, baseY + 29.4, baseY + 34.8, 3, lantern, depth, pointed: true, fill: 0.62);
    for (final dx in [-4.1, 4.1]) {
      _spire(canvas, x + dx, baseY + 28.3, baseY + 33.6, 0.5, tower, stone, depth);
    }
    for (final dx in [-2.9, 2.9]) {
      _spire(canvas, x + dx, baseY + 36.2, baseY + 40.4, 0.4, lantern, stone, depth);
    }
    _spire(canvas, x, baseY + 36.0, baseY + 53.0, 2.9, lantern, const Color(0xFF4A5966), depth);
    _floodlight(canvas, x, 5.0, 36.0, tower - side * 0.25);
  }

  void _oudeKerkUltra(Canvas canvas, double x, double z, double side, double depth) {
    if (depth > 220) return;
    const baseY = 1.35;
    const tilt = 2.0;
    const stone = Color(0xFFD5C4AB);
    final nave = z - side * 4.62;
    final tower = z - side * 3.92;
    // Décalage horizontal du clocher penché à la hauteur h
    double lean(double h) => tilt * (h / 29.0);

    for (final dx in [-10.0, -6.8, 6.8, 10.0]) {
      _archWindow(canvas, x + dx, baseY + 2.0, baseY + 10.0, 1.15, nave, _glass(depth, dx.toInt()), pointed: true);
    }
    _cornice(canvas, x - 12, x + 12, baseY + 12.0, nave, side, stone, depth);
    _poly(canvas, [
      Vec3(x - 12, baseY + 12.4, z - side * 4.5), Vec3(x + 12, baseY + 12.4, z - side * 4.5),
      Vec3(x + 10, baseY + 17.0, z), Vec3(x - 10, baseY + 17.0, z),
    ], _tone(const Color(0xFF444F59), depth));

    // Clocher redessiné devant la nef
    _poly(canvas, [
      Vec3(x - 4.2, baseY, tower), Vec3(x + 4.2, baseY, tower),
      Vec3(x + 3.8 + tilt, baseY + 29.0, tower), Vec3(x - 3.8 + tilt, baseY + 29.0, tower),
    ], _tone(const Color(0xFF8C4C3B), depth));
    _archWindow(canvas, x + lean(1), baseY, baseY + 5.6, 1.4, tower - side * 0.05,
        _tone(const Color(0xFF3A241C), depth), pointed: true);
    for (final h in [9.0, 16.0]) {
      _archWindow(canvas, x + lean(h), baseY + h, baseY + h + 4.6, 0.8, tower - side * 0.05, _glass(depth, h.toInt()),
          pointed: true);
    }
    for (final dx in [-1.5, 1.5]) {
      _archWindow(canvas, x + lean(24) + dx, baseY + 22.4, baseY + 27.4, 0.75, tower - side * 0.05,
          _tone(const Color(0xFF2E1D17), depth), pointed: true);
    }
    for (final h in [7.4, 14.6, 21.2, 29.0]) {
      _bar(canvas, Vec3(x - 4.2 + lean(h), baseY + h, tower - side * 0.1),
          Vec3(x + 4.2 + lean(h), baseY + h, tower - side * 0.1), 0.4, _tone(stone, depth));
    }
    // Quatre tourelles d'angle et grande flèche
    for (final dx in [-3.8, 3.8]) {
      _bar(canvas, Vec3(x + dx + lean(26), baseY + 26, tower), Vec3(x + dx + tilt, baseY + 31.5, tower), 1.1,
          _tone(const Color(0xFF7C4032), depth));
      _spire(canvas, x + dx + tilt, baseY + 31.5, baseY + 37.0, 0.75, tower - side * 0.05, const Color(0xFF39424B),
          depth);
    }
    _spire(canvas, x + tilt, baseY + 29.4, baseY + 44.0, 3.0, tower - side * 0.1, const Color(0xFF39424B), depth);
    _floodlight(canvas, x, 4.6, 28.0, tower - side * 0.25);
  }

  void _canalBridgeUltra(Canvas canvas, double x, double depth) {
    if (depth > 170) return;
    final halfW = _shoreZ + 0.5;
    final face = x - 0.15;
    double deck(double z) {
      final t = (z / halfW).abs();
      return 3.5 + 1.45 * (1 - t * t);
    }

    // Claveaux de pierre alternés et parapet en fer forgé
    for (int i = 1; i < 24; i++) {
      final z = -halfW + 2 * halfW * (i / 24);
      _bar(canvas, Vec3(face, deck(z) - 1.25, z), Vec3(face, deck(z) - 0.55, z), 0.22,
          _tone(i.isEven ? const Color(0xFFD6C7B2) : const Color(0xFF7A3527), depth), maxW: 2.6);
      _bar(canvas, Vec3(face, deck(z), z), Vec3(face, deck(z) + 1.2, z), 0.07, _tone(const Color(0xFF1E293B), depth),
          maxW: 1.2);
    }
    for (final pz in [-halfW, -halfW * 0.34, halfW * 0.34, halfW]) {
      _bar(canvas, Vec3(face, deck(pz), pz), Vec3(face, deck(pz) + 3.2, pz), 0.16,
          _tone(const Color(0xFF111827), depth));
      _dot(canvas, Vec3(face, deck(pz) + 3.4, pz), 0.28, _tone(const Color(0xFFF3ECD8), depth), maxR: 4.0);
      _lamp(canvas, Vec3(face, deck(pz) + 3.4, pz), 0.3);
    }
    // Bicyclettes appuyées au garde-corps
    for (final bz in [-halfW * 0.16, halfW * 0.52]) {
      final y = deck(bz) + 0.45;
      _strokePaint
        ..color = _tone(const Color(0xFF14202E), depth)
        ..strokeWidth = 1.0;
      for (final dz in [-0.75, 0.75]) {
        final wheel = project(Vec3(face - 0.2, y, bz + dz));
        if (wheel != null) {
          canvas.drawCircle(wheel.pt, (wheel.scale * 0.48).clamp(1.2, 7.0).toDouble(), _strokePaint);
        }
      }
      _bar(canvas, Vec3(face - 0.2, y, bz - 0.75), Vec3(face - 0.2, y + 0.75, bz), 0.08, const Color(0xFF9A2E2E),
          maxW: 1.2);
      _bar(canvas, Vec3(face - 0.2, y + 0.75, bz), Vec3(face - 0.2, y, bz + 0.75), 0.08, const Color(0xFF9A2E2E),
          maxW: 1.2);
    }
  }

  // ===========================================================================
  // SILHOUETTES D'HORIZON
  // ===========================================================================

  /// Reliefs, arêtes éclairées et lumières des monuments lointains.
  /// Les positions reprennent celles des silhouettes de base.
  void _horizonLandmarksUltra(Canvas canvas, Size size, double horizonY) {
    final night = theme.lightsOn;
    final rim = theme.sunColor.withOpacity(night ? 0.30 : 0.55);
    const warm = Color(0xFFFFD98A);

    void line(Offset a, Offset b, Color c, [double w = 1.0]) {
      _strokePaint
        ..color = c
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(a, b, _strokePaint);
    }

    void glow(Offset at, [double r = 1.2]) {
      if (!night) return;
      _fillPaint.color = warm.withOpacity(0.28);
      canvas.drawCircle(at, r * 2.6, _fillPaint);
      _fillPaint.color = warm;
      canvas.drawCircle(at, r, _fillPaint);
    }

    void domeRim(double cx, double baseY, double w, double h) {
      _strokePaint
        ..color = rim
        ..strokeWidth = 1.1;
      canvas.drawArc(
        Rect.fromCenter(center: Offset(cx, baseY), width: w, height: h),
        theme.sunDir.x >= 0 ? math.pi * 1.5 : math.pi,
        math.pi * 0.5,
        false,
        _strokePaint,
      );
      line(Offset(cx, baseY - h * 0.5), Offset(cx, baseY - h * 0.5 - 5), rim);
      glow(Offset(cx, baseY - h * 0.5 - 5), 0.9);
    }

    switch (scenery) {
      case Regatta3DScenery.nature:
        break;
      case Regatta3DScenery.paris:
        final scX = size.width * 0.28 - (camPos.x * 0.015 % 60);
        domeRim(scX, horizonY - 30, 16, 22);
        domeRim(scX - 11, horizonY - 25, 9, 12);
        domeRim(scX + 11, horizonY - 25, 9, 12);
        for (int i = -2; i <= 2; i++) {
          glow(Offset(scX + i * 5.0, horizonY - 16), 0.8);
        }
        final etX = size.width * 0.72 - (camPos.x * 0.012 % 50);
        for (final deck in const [
          [16.0, 8.0],
          [32.0, 4.6],
          [62.0, 2.4],
        ]) {
          final a = Offset(etX - deck[1], horizonY - deck[0]);
          final b = Offset(etX + deck[1], horizonY - deck[0]);
          line(a, b, night ? warm : rim, 1.4);
        }
        line(Offset(etX - 12, horizonY), Offset(etX - 2, horizonY - 62), night ? warm : rim);
        line(Offset(etX, horizonY - 74), Offset(etX, horizonY - 82), rim);
        break;
      case Regatta3DScenery.newYork:
        final sx = size.width * 0.18;
        // Statue de la Liberté au loin, dans la baie
        _fillPaint.color = theme.shade(const Color(0xFF5E9C8E), 0.9);
        canvas.drawRect(Rect.fromLTWH(sx - 5, horizonY - 11, 10, 12), _fillPaint);
        canvas.drawPath(
          Path()
            ..moveTo(sx - 4, horizonY - 11)
            ..lineTo(sx, horizonY - 30)
            ..lineTo(sx + 4, horizonY - 11)
            ..close(),
          _fillPaint,
        );
        canvas.drawCircle(Offset(sx, horizonY - 30), 2.4, _fillPaint);
        line(Offset(sx + 1, horizonY - 27), Offset(sx + 6, horizonY - 37), _fillPaint.color, 1.6);
        glow(Offset(sx + 6, horizonY - 38), 1.3);
        break;
      case Regatta3DScenery.venice:
        const positions = [0.18, 0.44, 0.68, 0.86];
        for (int i = 0; i < positions.length; i++) {
          final cx = size.width * positions[i];
          if (i.isEven) {
            domeRim(cx, horizonY - 6, 32, 28);
            for (int k = -2; k <= 2; k++) {
              glow(Offset(cx + k * 6.0, horizonY - 3), 0.8);
            }
          } else {
            line(Offset(cx + 4, horizonY - 5), Offset(cx + 4, horizonY - 38), rim);
            line(Offset(cx - 5, horizonY - 33), Offset(cx + 5, horizonY - 33), rim);
            line(Offset(cx, horizonY - 50), Offset(cx, horizonY - 55), rim);
            glow(Offset(cx, horizonY - 35), 1.1);
          }
        }
        break;
      case Regatta3DScenery.cairo:
        final shift = (camPos.x * 0.01) % 36;
        for (final p in const [
          [0.28, 54.0, 46.0],
          [0.44, 44.0, 38.0],
          [0.56, 28.0, 24.0],
        ]) {
          final cx = size.width * p[0] - shift;
          final halfW = p[1];
          final h = p[2];
          for (double k = 0.18; k < 0.9; k += 0.14) {
            line(Offset(cx - halfW * (1 - k), horizonY - h * k), Offset(cx + halfW * (1 - k), horizonY - h * k),
                Colors.black.withOpacity(0.14), 0.7);
          }
          line(Offset(cx, horizonY - h), Offset(cx - halfW, horizonY), rim);
        }
        // Citadelle : coupole et minarets
        final mx = size.width * 0.78 - shift;
        _fillPaint.color = theme.shade(const Color(0xFF8C7458), 0.85);
        canvas.drawRect(Rect.fromLTWH(mx - 18, horizonY - 14, 36, 15), _fillPaint);
        canvas.drawArc(Rect.fromCenter(center: Offset(mx, horizonY - 14), width: 24, height: 22), math.pi, math.pi,
            true, _fillPaint);
        for (final dx in [-16.0, 16.0]) {
          line(Offset(mx + dx, horizonY - 12), Offset(mx + dx, horizonY - 44), _fillPaint.color, 2.2);
          glow(Offset(mx + dx, horizonY - 44), 1.0);
        }
        domeRim(mx, horizonY - 14, 24, 22);
        break;
      case Regatta3DScenery.london:
        final shift = (camPos.x * 0.025) % 90;
        final stPaulX = size.width * 0.24 - shift * 0.2;
        domeRim(stPaulX, horizonY - 18, 28, 28);
        for (int k = -2; k <= 2; k++) {
          line(Offset(stPaulX + k * 5.0, horizonY - 17), Offset(stPaulX + k * 5.0, horizonY - 7), rim, 0.8);
          glow(Offset(stPaulX + k * 5.0, horizonY - 7), 0.7);
        }
        // Tour Élisabeth au loin
        final bx = size.width * 0.12 - shift * 0.2;
        _fillPaint.color = theme.shade(const Color(0xFF8A7656), 0.85);
        canvas.drawRect(Rect.fromLTWH(bx - 4, horizonY - 46, 8, 47), _fillPaint);
        canvas.drawPath(
          Path()
            ..moveTo(bx - 5, horizonY - 46)
            ..lineTo(bx, horizonY - 60)
            ..lineTo(bx + 5, horizonY - 46)
            ..close(),
          _fillPaint,
        );
        _fillPaint.color = night ? const Color(0xFFFFF0B8) : const Color(0xFFF1EAD8);
        canvas.drawCircle(Offset(bx, horizonY - 40), 2.8, _fillPaint);
        final shardX = size.width * 0.74 - shift * 0.2;
        for (double k = 0.15; k < 0.9; k += 0.15) {
          line(Offset(shardX - 11 * (1 - k), horizonY - 68 * k), Offset(shardX + 11 * (1 - k), horizonY - 68 * k),
              rim.withOpacity(0.25), 0.7);
        }
        break;
      case Regatta3DScenery.istanbul:
        final shift = (camPos.x * 0.02) % 80;
        for (final m in const [
          [0.28, 0.95],
          [0.68, 1.1],
        ]) {
          final cx = size.width * m[0] - shift * 0.2;
          final sc = m[1];
          final baseY = horizonY - 14.0 * sc;
          domeRim(cx, baseY, 30 * sc, 24 * sc);
          for (final dx in [-18.0, -13.0, 13.0, 18.0]) {
            final tip = Offset(cx + dx * sc, baseY - 22 * sc);
            line(tip, tip.translate(0, -6 * sc), rim);
            glow(Offset(cx + dx * sc, baseY - 14 * sc), 0.9);
          }
          for (int k = -2; k <= 2; k++) {
            glow(Offset(cx + k * 5.0 * sc, baseY - 2), 0.7);
          }
        }
        break;
      case Regatta3DScenery.budapest:
        final cx = size.width * 0.52;
        for (int i = -8; i <= 8; i++) {
          final x = cx + i * 10.0;
          line(Offset(x, horizonY - 18), Offset(x, horizonY - 25), rim.withOpacity(0.45));
          glow(Offset(x + 3, horizonY - 9), 0.8);
        }
        domeRim(cx, horizonY - 34, 28, 30);
        break;
      case Regatta3DScenery.phnomPenh:
        for (final rx in [0.24, 0.62, 0.80]) {
          final px = size.width * rx;
          for (final t in const [
            [6.0, 17.0],
            [13.0, 12.0],
            [20.0, 7.0],
          ]) {
            final a = Offset(px - t[1], horizonY - t[0]);
            final b = Offset(px + t[1], horizonY - t[0]);
            line(a, b, rim, 1.4);
            line(a, a.translate(-2.5, -3.5), rim);
            line(b, b.translate(2.5, -3.5), rim);
          }
          line(Offset(px, horizonY - 34), Offset(px, horizonY - 43), rim);
          glow(Offset(px, horizonY - 43), 1.0);
        }
        break;
      case Regatta3DScenery.delft:
        final nkX = size.width * 0.68 - (camPos.x * 0.01 % 40);
        line(Offset(nkX + 6, horizonY), Offset(nkX + 6, horizonY - 42), rim);
        line(Offset(nkX, horizonY - 78), Offset(nkX, horizonY - 84), rim);
        glow(Offset(nkX, horizonY - 35), 1.6);
        for (double y = 12; y < 30; y += 8) {
          glow(Offset(nkX, horizonY - y), 0.8);
        }
        final okX = size.width * 0.27 - (camPos.x * 0.01 % 36);
        line(Offset(okX + 6, horizonY), Offset(okX + 6.5, horizonY - 48), rim);
        for (final dx in [-4.5, 6.5]) {
          line(Offset(okX + dx, horizonY - 48), Offset(okX + dx, horizonY - 55), rim, 1.6);
        }
        glow(Offset(okX + 1, horizonY - 38), 1.2);
        break;
    }
  }
}
