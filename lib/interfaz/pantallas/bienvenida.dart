/// Primera pantalla: crear la identidad. No pide correo, teléfono ni contraseña.
library;

import 'package:flutter/material.dart';

import '../central.dart';
import '../tema.dart';

class Bienvenida extends StatefulWidget {
  const Bienvenida({super.key});

  @override
  State<Bienvenida> createState() => _BienvenidaState();
}

class _BienvenidaState extends State<Bienvenida> {
  final _nombre = TextEditingController();
  bool _visible = false;
  bool _ayudar = true;

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _crear(Central c) => intentar(context, () async {
        c.nodo.crearIdentidad(_nombre.text);
        c.nodo
          ..ponerOpcion('visible', _visible)
          ..ponerOpcion('retransmitir', _ayudar);
        await c.encender();
      });

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            const SizedBox(height: 92, child: CustomPaint(painter: _PintorEnlace())),
            const SizedBox(height: 32),
            Text('Sigue hablando cuando no hay señal', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            Text(
                'Synchronichat pasa tus mensajes de teléfono en teléfono, cifrados, por Bluetooth, Wi-Fi o radio. '
                'Tu cuenta se crea aquí mismo, sin correo ni número.',
                style: letra(16, color: Tono.tenue)),
            const SizedBox(height: 28),
            TextField(
              key: const Key('alias'),
              controller: _nombre,
              textCapitalization: TextCapitalization.words,
              maxLength: 24,
              decoration: const InputDecoration(labelText: 'Tu nombre o alias'),
              onSubmitted: (_) => _crear(c),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ayudar a llevar mensajes de otros'),
              subtitle: const Text('Van cifrados: tu teléfono los transporta sin poder leerlos.'),
              value: _ayudar,
              onChanged: (v) => setState(() => _ayudar = v),
            ),
            SwitchListTile(
              key: const Key('visible'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Aparecer en «Personas cerca»'),
              subtitle: const Text('Quien esté a tu lado podrá ver tu nombre y escribirte.'),
              value: _visible,
              onChanged: (v) => setState(() => _visible = v),
            ),
            const SizedBox(height: 20),
            FilledButton(key: const Key('crear'), onPressed: () => _crear(c), child: const Text('Crear mi identidad')),
          ],
        ),
      ),
    );
  }
}

/// Tres nodos unidos por una onda: la misma figura del icono.
class _PintorEnlace extends CustomPainter {
  const _PintorEnlace();

  @override
  void paint(Canvas c, Size s) {
    Offset p(double x, double y) => Offset(s.height * x * 1.6, s.height * y);
    final linea = Paint()
      ..color = Tono.bluetooth
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    c.drawPath(
        Path()
          ..moveTo(p(.12, .85).dx, p(.12, .85).dy)
          ..cubicTo(p(.35, -.2).dx, p(.35, -.2).dy, p(.5, .1).dx, p(.5, .1).dy, p(.55, .5).dx, p(.55, .5).dy)
          ..cubicTo(p(.6, .9).dx, p(.6, .9).dy, p(.75, 1.2).dx, p(.75, 1.2).dy, p(.98, .15).dx, p(.98, .15).dy),
        linea);
    c.drawCircle(p(.12, .85), 12, Paint()..color = Tono.radio);
    c.drawCircle(p(.55, .5), 9, Paint()..color = Tono.claro);
    c.drawCircle(p(.98, .15), 12, Paint()..color = Tono.wifi);
  }

  @override
  bool shouldRepaint(_PintorEnlace o) => false;
}
