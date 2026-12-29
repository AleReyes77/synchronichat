/// Mapa de nodos y diagnóstico: qué medios están encendidos, quién está cerca y qué pasa con los mensajes.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../nucleo/enrutador.dart';
import '../../nucleo/nodo.dart';
import '../../nucleo/transporte.dart';
import '../../nucleo/transportes/radio_kiss.dart';
import '../../plataforma/puente.dart';
import '../central.dart';
import '../tema.dart';
import 'inicio.dart';

class PantallaRed extends StatelessWidget {
  const PantallaRed({super.key});

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context), red = c.nodo.red;
    final b = c.nodo.almacen.resumenBuzon();
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        SizedBox(
          height: 270,
          child: Semantics(
            label: '${red.vecinos.length} teléfonos conectados directamente',
            child: CustomPaint(painter: _PintorNodos(red.vecinos.values.toList())),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              _Leyenda(Tono.bluetooth, 'Bluetooth'),
              _Leyenda(Tono.wifi, 'Wi-Fi'),
              _Leyenda(Tono.radio, 'Radio'),
            ],
          ),
        ),
        Seccion(
          'Medios de comunicación',
          hijos: [
            for (final t in <Transporte>[c.ble, c.wifi])
              SwitchListTile(
                secondary: Icon(
                  t.medio == Medio.bluetooth ? Icons.bluetooth : Icons.wifi,
                  color: t.activo ? Tono.de(t.medio) : Tono.tenue,
                ),
                title: Text(t.medio.nombre),
                subtitle: Text('${t.estado} · ${t.medio.alcance}'),
                value: c.usa(t.medio),
                onChanged: (v) => c.ponerUso(t.medio, v),
              ),
            ListTile(
              leading: Icon(Icons.wifi_tethering, color: c.wifiDirectoActivo ? Tono.wifi : Tono.tenue),
              title: const Text('Wi-Fi Direct'),
              subtitle: const Text('Une dos teléfonos sin router'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => ir(context, const _PantallaWifiDirecto()),
            ),
            ListTile(
              leading: Icon(
                Icons.settings_input_antenna,
                color: (red.radio?.activo ?? false) ? Tono.radio : Tono.tenue,
              ),
              title: const Text('Radio externa'),
              subtitle: Text(red.radio?.estado ?? 'Conecta una radio LoRa por USB o Bluetooth'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => ir(context, const _PantallaRadio()),
            ),
            ListTile(
              key: const Key('ip'),
              leading: const Icon(Icons.lan_outlined, color: Tono.tenue),
              title: const Text('Conectar por dirección'),
              subtitle: const Text('Si la red Wi-Fi no deja que se encuentren solos'),
              onTap: () => intentar(context, () async {
                final propias = await c.wifi.misDirecciones();
                if (!context.mounted) return;
                final t = await pedirTexto(
                  context,
                  'Dirección del otro teléfono',
                  pista: propias.firstOrNull ?? '192.168.1.20:47474',
                  accion: 'Conectar',
                );
                final partes = t?.trim().split(':');
                if (partes == null) return;
                final puerto = partes.length == 2 ? int.tryParse(partes[1]) : null;
                if (puerto == null) throw const Aviso('Escríbela así: 192.168.1.20:47474');
                await c.wifi.conectarA(partes[0], puerto);
              }),
            ),
          ],
        ),
        Seccion(
          'Mensajes en tránsito',
          hijos: [
            _Dato('Míos por entregar', '${b.propios}'),
            _Dato('De otras personas (cifrados)', '${b.ajenos} · ${(b.bytesAjenos / 1024).ceil()} KB'),
            _Dato('Ayudé a pasar', '${red.reenviados}'),
            _Dato('Rechazados por seguridad', '${red.descartados}'),
          ],
        ),
        Seccion(
          'Actividad',
          hijos: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                red.registro.isEmpty ? 'Sin actividad todavía' : red.registro.reversed.take(25).join('\n'),
                style: letra(13, mono: true, color: Tono.tenue, alto: 1.6),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Leyenda extends StatelessWidget {
  const _Leyenda(this.color, this.texto);
  final Color color;
  final String texto;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 16, height: 3, color: color),
      const SizedBox(width: 6),
      Text(texto, style: letra(13, color: Tono.tenue)),
    ],
  );
}

class _Dato extends StatelessWidget {
  const _Dato(this.nombre, this.valor);
  final String nombre;
  final String valor;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Row(
      children: [
        Expanded(child: Text(nombre)),
        Text(valor, style: letra(15, mono: true)),
      ],
    ),
  );
}

/// Yo al centro, mis vecinos alrededor, y puntos pequeños por cada persona alcanzable a través de ellos.
class _PintorNodos extends CustomPainter {
  _PintorNodos(this.vecinos);
  final List<Vecino> vecinos;

  @override
  void paint(Canvas c, Size s) {
    final centro = s.center(Offset.zero), radio = min(s.width, s.height) * .34;
    for (final k in [.5, 1.0, 1.35]) {
      c.drawCircle(
        centro,
        radio * k,
        Paint()
          ..color = Tono.linea.withValues(alpha: .6)
          ..style = PaintingStyle.stroke,
      );
    }
    for (var i = 0; i < vecinos.length; i++) {
      final v = vecinos[i], angulo = -pi / 2 + 2 * pi * i / vecinos.length;
      final p = centro + Offset(cos(angulo), sin(angulo)) * radio;
      final medios = v.medios.toList();
      for (var m = 0; m < medios.length; m++) {
        final lado = Offset(-sin(angulo), cos(angulo)) * (m * 5.0);
        c.drawLine(
          centro + lado,
          p + lado,
          Paint()
            ..color = Tono.de(medios[m])
            ..strokeWidth = 3,
        );
      }
      final lejanos = (v.rutas.values.where((x) => x > 1).length / 9).ceil().clamp(0, 6);
      for (var k = 0; k < lejanos; k++) {
        final a = angulo + (k - (lejanos - 1) / 2) * .28;
        c.drawCircle(centro + Offset(cos(a), sin(a)) * radio * 1.35, 4, Paint()..color = Tono.tenue);
      }
      c.drawCircle(p, 13, Paint()..color = medios.isEmpty ? Tono.linea : Tono.de(medios.first));
      // El nombre va donde no pasa la línea: al lado si el teléfono está arriba o abajo, y si no, encima o debajo.
      final alLado = cos(angulo).abs() < .7;
      final hacia = alLado ? Offset(cos(angulo) < -.01 ? -1 : 1, 0) : Offset(0, sin(angulo) < 0 ? -1 : 1);
      _texto(c, v.tarjeta?.alias ?? v.id.substring(0, 4), p, Tono.claro, hacia);
    }
    c.drawCircle(centro, 17, Paint()..color = Tono.claro);
    _texto(c, 'Tú', centro, Tono.noche);
  }

  /// Escribe centrado en un punto o, si se indica hacia dónde, junto al círculo que hay en él.
  void _texto(Canvas c, String t, Offset p, Color color, [Offset hacia = Offset.zero]) {
    final x = TextPainter(
      text: TextSpan(
        text: t,
        style: letra(13, peso: 600, color: color),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 100);
    final lugar = p + Offset(hacia.dx * (20 + x.width / 2), hacia.dy * (16 + x.height / 2));
    x.paint(c, lugar - Offset(x.width / 2, x.height / 2));
  }

  @override
  bool shouldRepaint(_PintorNodos o) => true;
}

class _PantallaWifiDirecto extends StatelessWidget {
  const _PantallaWifiDirecto();

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Wi-Fi Direct')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Los dos teléfonos deben estar en esta pantalla y buscando. '
            'Al elegir uno, al otro le aparece un aviso que debe aceptar.',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => intentar(context, c.wifiDirectoActivo ? c.detenerWifiDirecto : c.buscarWifiDirecto),
            child: Text(c.wifiDirectoActivo ? 'Detener' : 'Buscar teléfonos'),
          ),
          const SizedBox(height: 16),
          if (c.wifiDirectoActivo && c.wifiDirecto.isEmpty) const Center(child: Text('Buscando…')),
          for (final d in c.wifiDirecto)
            ListTile(
              leading: const Icon(Icons.smartphone),
              title: Text(d.nombre),
              subtitle: Text(d.direccion),
              onTap: () => intentar(context, () => Puente.pedir<void>('wfd.conectar', {'direccion': d.direccion})),
            ),
        ],
      ),
    );
  }
}

class _PantallaRadio extends StatefulWidget {
  const _PantallaRadio();

  @override
  State<_PantallaRadio> createState() => _PantallaRadioState();
}

class _PantallaRadioState extends State<_PantallaRadio> {
  List<({String ruta, String nombre})>? _radios;
  String? _ruta;
  ConfiguracionRadio _config = ConfiguracionRadio.preajustes.first;
  final _clave = TextEditingController();

  @override
  void dispose() {
    _clave.dispose();
    super.dispose();
  }

  Future<void> _buscar() => intentar(context, () async {
    await Puente.permiso('cerca');
    final l = await Puente.pedir<List<Object?>>('radio.listar') ?? const [];
    setState(() {
      _radios = [for (final m in l.cast<Evento>()) (ruta: '${m['ruta']}', nombre: '${m['nombre']}')];
      _ruta = _radios!.firstOrNull?.ruta;
    });
  });

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context), radio = c.nodo.red.radio;
    if (radio != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Radio externa')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(radio.estado, style: letra(17, peso: 600)),
            const SizedBox(height: 8),
            const Text('Los mensajes cortos y las emergencias saldrán por radio cuando no haya otra forma.'),
            const SizedBox(height: 20),
            OutlinedButton(onPressed: c.desconectarRadio, child: const Text('Desconectar')),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Radio externa')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Funciona con radios LoRa que tengan el firmware RNode. Conéctala por cable USB '
            'o empareja su Bluetooth en los ajustes de Android.',
          ),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _buscar, child: const Text('Buscar radios')),
          if (_radios != null && _radios!.isEmpty)
            const Padding(padding: EdgeInsets.only(top: 12), child: Text('No se encontró ninguna radio conectada.')),
          if (_radios?.isNotEmpty ?? false) ...[
            const SizedBox(height: 16),
            DropdownMenu<String>(
              label: const Text('Radio'),
              expandedInsets: EdgeInsets.zero,
              initialSelection: _ruta,
              onSelected: (v) => _ruta = v,
              dropdownMenuEntries: [for (final r in _radios!) DropdownMenuEntry(value: r.ruta, label: r.nombre)],
            ),
            const SizedBox(height: 16),
            DropdownMenu<ConfiguracionRadio>(
              label: const Text('Región'),
              expandedInsets: EdgeInsets.zero,
              initialSelection: _config,
              onSelected: (v) => _config = v!,
              dropdownMenuEntries: [
                for (final p in ConfiguracionRadio.preajustes) DropdownMenuEntry(value: p, label: p.nombre),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Elige la frecuencia permitida en tu país. Transmitir en otra puede ser ilegal.',
              style: letra(13, color: Tono.radio),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _clave,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Clave de red (opcional)',
                helperText: 'Quienes usen la misma ocultan hasta la cabecera',
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => intentar(context, () async {
                if (_ruta != null) await c.conectarRadio(_ruta!, _config, _clave.text);
              }),
              child: const Text('Conectar'),
            ),
          ],
        ],
      ),
    );
  }
}
