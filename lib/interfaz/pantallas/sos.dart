/// Botón de emergencia. Hay que mantenerlo pulsado 2 segundos, para no activarlo sin querer.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../nucleo/modelos.dart';
import '../../plataforma/puente.dart';
import '../central.dart';
import '../tema.dart';

class PantallaSos extends StatefulWidget {
  const PantallaSos({super.key});

  @override
  State<PantallaSos> createState() => _PantallaSosState();
}

class _PantallaSosState extends State<PantallaSos> with SingleTickerProviderStateMixin {
  late final AnimationController _pulsado = AnimationController(vsync: this, duration: const Duration(seconds: 2))
    ..addStatusListener((e) {
      if (e == AnimationStatus.completed) unawaited(_activar());
    });
  final _texto = TextEditingController();
  bool _abierto = false;

  @override
  void dispose() {
    _pulsado.dispose();
    _texto.dispose();
    super.dispose();
  }

  Future<void> _activar() => intentar(context, () async {
    _pulsado.reset();
    final c = Central.de(context);
    await Puente.permiso('gps');
    await c.nodo.iniciarSos(_texto.text, canalAbierto: _abierto);
    await c.encender();
  });

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context), nodo = c.nodo, activo = nodo.sosActivo;
    final gente = nodo.deConfianza;
    final marcados = nodo.contactos.values.any((x) => x.confianza && x.estado == EstadoContacto.aceptado);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 8),
        Center(
          child: Semantics(
            button: true,
            label: activo ? 'SOS activo' : 'Mantén pulsado 2 segundos para pedir ayuda',
            child: GestureDetector(
              key: const Key('sos'),
              onTapDown: activo ? null : (_) => _pulsado.forward(),
              onTapUp: (_) => _pulsado.reverse(),
              onTapCancel: () => _pulsado.reverse(),
              child: AnimatedBuilder(
                animation: _pulsado,
                builder: (_, _) => SizedBox.square(
                  dimension: 210,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: activo ? null : _pulsado.value,
                        strokeWidth: 10,
                        color: Tono.alerta,
                        backgroundColor: Tono.panel,
                      ),
                      Center(
                        child: Container(
                          width: 164,
                          height: 164,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Tono.alerta),
                          child: Text('SOS', style: letra(46, peso: 800, color: Tono.noche)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          activo ? 'Pidiendo ayuda. Tu ubicación se envía sola.' : 'Mantén pulsado 2 segundos',
          textAlign: TextAlign.center,
          style: letra(18, peso: 650),
        ),
        const SizedBox(height: 6),
        Text(
          gente.isEmpty
              ? 'Aún no tienes contactos. Solo saldrá por el canal abierto, si lo activas.'
              : 'Lo recibirán ${marcados ? 'tus contactos de confianza' : 'todos tus contactos'}: '
                    '${gente.map((x) => x.nombre).join(', ')}.',
          textAlign: TextAlign.center,
          style: letra(15, color: Tono.tenue),
        ),
        const SizedBox(height: 24),
        if (activo)
          FilledButton(
            onPressed: () => intentar(context, () async {
              await nodo.terminarSos();
              await c.encender();
            }),
            child: const Text('Estoy a salvo'),
          )
        else ...[
          TextField(
            controller: _texto,
            maxLength: 120,
            decoration: const InputDecoration(labelText: '¿Qué pasa? (opcional)', hintText: 'El puente está bloqueado'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Avisar también a desconocidos'),
            subtitle: const Text('Usa el canal abierto #sos: cualquiera cerca con la app verá tu nombre y ubicación.'),
            value: _abierto,
            onChanged: (v) => setState(() => _abierto = v),
          ),
        ],
        const SizedBox(height: 24),
        Text(
          'Synchronichat no reemplaza a los servicios de emergencia. Si tienes señal, llama primero.',
          textAlign: TextAlign.center,
          style: letra(13, color: Tono.tenue),
        ),
      ],
    );
  }
}
