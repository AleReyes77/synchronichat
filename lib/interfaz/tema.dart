/// Colores, letras y piezas visuales. La regla principal: el color dice por dónde viaja un mensaje.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../nucleo/transporte.dart';

class Tono {
  static const noche = Color(0xFF0F1C24);
  static const panel = Color(0xFF172932);
  static const relieve = Color(0xFF213842);
  static const linea = Color(0xFF2F4954);
  static const claro = Color(0xFFEFF5F6);
  static const tenue = Color(0xFF9FB5BE);

  static const bluetooth = Color(0xFF7DB2FF);
  static const wifi = Color(0xFF4FD1A5);
  static const radio = Color(0xFFF2B441);
  static const alerta = Color(0xFFFF6B5E);

  static Color de(Medio m) => switch (m) {
    Medio.bluetooth => bluetooth,
    Medio.wifi => wifi,
    Medio.radio => radio,
  };

  static Color? deNombre(String? n) => n == null ? null : de(Medio.values.byName(n));
}

/// Atkinson Hyperlegible: letra creada para leerse bien con baja visión, útil también con prisa o de noche.
TextStyle letra(double tamano, {double peso = 400, Color? color, bool mono = false, double alto = 1.35}) => TextStyle(
  fontFamily: mono ? 'AtkinsonMono' : 'Atkinson',
  fontSize: tamano,
  fontWeight: FontWeight.values[(peso ~/ 100 - 1).clamp(0, 8)],
  fontVariations: [FontVariation('wght', peso)],
  height: alto,
  color: color,
);

ThemeData temaApp() {
  const esquema = ColorScheme.dark(
    primary: Tono.wifi,
    onPrimary: Tono.noche,
    secondary: Tono.bluetooth,
    onSecondary: Tono.noche,
    surface: Tono.noche,
    onSurface: Tono.claro,
    onSurfaceVariant: Tono.tenue,
    surfaceContainerHighest: Tono.relieve,
    outline: Tono.linea,
    error: Tono.alerta,
    onError: Tono.noche,
  );
  final base = ThemeData(colorScheme: esquema, useMaterial3: true, fontFamily: 'Atkinson');
  return base.copyWith(
    scaffoldBackgroundColor: Tono.noche,
    textTheme: base.textTheme.copyWith(
      headlineMedium: letra(28, peso: 700, alto: 1.15),
      titleLarge: letra(20, peso: 650),
      titleMedium: letra(17, peso: 600),
      bodyLarge: letra(16),
      bodyMedium: letra(15),
      bodySmall: letra(13, color: Tono.tenue),
      labelLarge: letra(15, peso: 650),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Tono.noche,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: letra(20, peso: 650),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 50), textStyle: letra(16, peso: 650)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 50),
        foregroundColor: Tono.claro,
        side: const BorderSide(color: Tono.linea),
        textStyle: letra(16, peso: 600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Tono.panel,
      hintStyle: letra(16, color: Tono.tenue),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Tono.panel,
      indicatorColor: Tono.relieve,
      height: 68,
      labelTextStyle: WidgetStatePropertyAll(letra(13, peso: 600)),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(color: s.contains(WidgetState.selected) ? Tono.wifi : Tono.tenue),
      ),
    ),
    dividerTheme: const DividerThemeData(color: Tono.linea, thickness: 1, space: 1),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Tono.relieve,
      contentTextStyle: letra(15, color: Tono.claro),
      behavior: SnackBarBehavior.floating,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 88), // Deja libre la barra para escribir.
    ),
    dialogTheme: const DialogThemeData(backgroundColor: Tono.panel),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Tono.panel, showDragHandle: true),
  );
}

/// Huella visual de una persona: ondas que salen de su clave pública. Es muy difícil que dos personas compartan dibujo.
class HuellaVisual extends StatelessWidget {
  const HuellaVisual(this.id, {this.lado = 46, super.key});
  final String id;
  final double lado;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: lado,
    child: ClipOval(child: CustomPaint(painter: _PintorHuella(id))),
  );
}

class _PintorHuella extends CustomPainter {
  _PintorHuella(this.id);
  final String id;

  @override
  void paint(Canvas c, Size s) {
    int byte(int i) => i * 2 + 2 <= id.length ? int.tryParse(id.substring(i * 2, i * 2 + 2), radix: 16) ?? 0 : 0;
    final tono = byte(0) / 256 * 360;
    final fondo = HSLColor.fromAHSL(1, tono, .35, .2).toColor();
    c.drawRect(Offset.zero & s, Paint()..color = fondo);
    for (var k = 0; k < 4; k++) {
      final color = HSLColor.fromAHSL(1, (tono + 40 + byte(k + 1) / 256 * 200) % 360, .7, .68).toColor();
      final y = s.height * (.2 + k * .2), amplitud = s.height * (.05 + byte(k + 5) / 256 * .13);
      final vueltas = 1 + byte(k + 9) % 3, fase = byte(k + 12) / 256 * 2 * pi;
      final camino = Path();
      for (var x = 0.0; x <= s.width; x += s.width / 40) {
        final yy = y + sin(x / s.width * 2 * pi * vueltas + fase) * amplitud;
        x == 0 ? camino.moveTo(x, yy) : camino.lineTo(x, yy);
      }
      c.drawPath(
        camino,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = s.width * .055,
      );
    }
  }

  @override
  bool shouldRepaint(_PintorHuella o) => o.id != id;
}

/// Dibuja un código QR negro sobre blanco, para que cualquier cámara lo lea.
class CodigoQr extends StatelessWidget {
  const CodigoQr(this.texto, {super.key});
  final String texto;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Código QR de tu tarjeta de contacto',
    child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _PintorQr(
            QrImage(QrCode(payload: QrPayload.fromString(texto), errorCorrectLevel: QrErrorCorrectLevel.low)),
          ),
        ),
      ),
    ),
  );
}

class _PintorQr extends CustomPainter {
  _PintorQr(this.qr);
  final QrImage qr;

  @override
  void paint(Canvas c, Size s) {
    final n = qr.moduleCount, lado = s.width / n;
    final tinta = Paint()..color = Tono.noche;
    for (var f = 0; f < n; f++) {
      for (var k = 0; k < n; k++) {
        // Se agranda un poco cada cuadro para que no queden líneas blancas entre ellos.
        if (qr.isDark(f, k)) c.drawRect(Rect.fromLTWH(k * lado, f * lado, lado + .4, lado + .4), tinta);
      }
    }
  }

  @override
  bool shouldRepaint(_PintorQr o) => false;
}

/// El recorrido de un mensaje: un punto por teléfono, unidos por una línea del color del medio.
class Recorrido extends StatelessWidget {
  const Recorrido({required this.saltos, required this.color, super.key});
  final int saltos;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: saltos == 1 ? 'Llegó directo' : 'Pasó por ${saltos - 1} teléfonos',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i <= min(saltos, 6); i++) ...[
          if (i > 0) Container(width: 10, height: 1.5, color: color.withValues(alpha: .6)),
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i == 0 || i == min(saltos, 6) ? color : Colors.transparent,
              border: Border.all(color: color, width: 1.5),
            ),
          ),
        ],
      ],
    ),
  );
}

/// Caja con título usada en varias pantallas.
class Seccion extends StatelessWidget {
  const Seccion(this.titulo, {required this.hijos, super.key});
  final String titulo;
  final List<Widget> hijos;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(titulo, style: letra(17, peso: 650)),
        ),
        Material(
          color: Tono.panel,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: hijos),
        ),
      ],
    ),
  );
}

void avisar(BuildContext c, Object mensaje) => ScaffoldMessenger.of(c)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text('$mensaje')));

/// Ejecuta algo que puede fallar y muestra el motivo en palabras claras.
Future<void> intentar(BuildContext c, Future<void> Function() f) async {
  try {
    await f();
  } on Exception catch (e) {
    if (c.mounted) avisar(c, e is FormatException ? e.message : e);
  }
}

Future<bool> confirmar(BuildContext c, String titulo, String texto, String accion, {bool peligro = false}) async =>
    await showDialog<bool>(
      context: c,
      builder: (c) => AlertDialog(
        title: Text(titulo),
        content: Text(texto),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(
            style: peligro ? FilledButton.styleFrom(backgroundColor: Tono.alerta) : null,
            onPressed: () => Navigator.pop(c, true),
            child: Text(accion),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> pedirTexto(
  BuildContext c,
  String titulo, {
  String pista = '',
  String inicial = '',
  String accion = 'Guardar',
}) {
  final campo = TextEditingController(text: inicial);
  return showDialog<String>(
    context: c,
    builder: (c) => AlertDialog(
      title: Text(titulo),
      content: TextField(
        controller: campo,
        autofocus: true,
        decoration: InputDecoration(hintText: pista),
        onSubmitted: (t) => Navigator.pop(c, t),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(c, campo.text), child: Text(accion)),
      ],
    ),
  );
}
