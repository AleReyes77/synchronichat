import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:synchronichat/nucleo/modelos.dart';
import 'package:synchronichat/nucleo/sodio.dart';
import 'package:synchronichat/nucleo/transporte.dart';
import 'package:synchronichat/nucleo/transportes/radio_kiss.dart';
import 'package:synchronichat/nucleo/transportes/red_local.dart';

import 'apoyo.dart';

/// Placa LoRa de mentira: contesta como una RNode y pasa lo emitido a las demás del mismo "aire".
class PlacaFalsa implements PuertoSerie {
  PlacaFalsa(this.aire) {
    aire.add(this);
  }
  final List<PlacaFalsa> aire;
  final Kiss _kiss = Kiss();
  final StreamController<Uint8List> _entrada = StreamController();
  final List<Uint8List> emitido = [];

  @override
  Stream<Uint8List> get entrada => _entrada.stream;

  @override
  void escribir(Uint8List datos) {
    for (final (comando, cuerpo) in _kiss.decodificar(datos)) {
      if (comando == 0x08) _entrada.add(Kiss.codificar(0x08, const [0x46]));
      if (comando == 0x00) {
        emitido.add(cuerpo);
        for (final p in aire.where((p) => p != this)) {
          p._entrada.add(Kiss.codificar(0x00, cuerpo));
        }
      }
    }
  }

  @override
  Future<void> cerrar() async {
    aire.remove(this);
    unawaited(_entrada.close());
  }
}

void main() {
  tearDown(cerrarPersonas);

  test('KISS: cualquier byte viaja bien, aunque llegue partido', () {
    final datos = List.generate(256, (i) => i), trama = Kiss.codificar(0, datos), k = Kiss();
    final salida = [
      for (final b in trama) ...k.decodificar(Uint8List.fromList([b])),
    ];
    expect(salida.single.$1, 0);
    expect(salida.single.$2, datos);
  });

  test('radio: el tiempo en el aire coincide con la fórmula del fabricante', () {
    const c = ConfiguracionRadio('x', 915000000);
    // SF9, 125 kHz, CR 4/5, 20 bytes: 185,3 ms según la calculadora de Semtech.
    expect(c.segundosEnAire(20), closeTo(.1853, .001));
    final d = ConfiguracionRadio.leer(ConfiguracionRadio.preajustes[1].serializar());
    expect([d.nombre, d.frecuencia, d.aire], ['Europa 868 MHz', 868100000, .01]);
  });

  test('radio: dos personas a kilómetros se escriben sin otro medio', () async {
    final reloj = RelojFalso(), aire = <PlacaFalsa>[];
    final ana = await persona('Ana', reloj), beto = await persona('Beto', reloj);
    presentar(ana, beto);
    final clave = Sodio.i.aleatorio(32), config = ConfiguracionRadio.preajustes.first;
    final placaA = PlacaFalsa(aire);
    await ana.red.ponerRadio(RadioKiss(placaA, config, claveRed: clave, reloj: reloj.leer));
    await beto.red.ponerRadio(RadioKiss(PlacaFalsa(aire), config, claveRed: clave, reloj: reloj.leer));
    final m = ana.enviarTexto('c:${beto.miId}', 'Estamos en la colina');
    await hasta(() => beto.mensajes('c:${ana.miId}').isNotEmpty, nodos: [ana, beto], motivo: 'radio');
    expect(beto.mensajes('c:${ana.miId}').single.medio, 'radio');
    await hasta(() => ana.mensaje(m.id)!.estado == EstadoMensaje.entregado, nodos: [ana, beto], motivo: 'acuse');
    // La cabecera también va tapada por la clave de red.
    expect(placaA.emitido.every((p) => p[0] != 0x10 || p.length > 40), isTrue);
  });

  test('radio: respeta el límite legal de tiempo en el aire', () async {
    final reloj = RelojFalso();
    final r = RadioKiss(PlacaFalsa([]), ConfiguracionRadio.preajustes[1], reloj: reloj.leer);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.activo, isTrue);
    var n = 0;
    while (r.emitir(Uint8List(200))) {
      n++;
    }
    expect(n * r.configuracion.segundosEnAire(200), lessThanOrEqualTo(36));
    expect(n, greaterThan(20));
    reloj.pasar(const Duration(minutes: 61));
    expect(r.emitir(Uint8List(200)), isTrue);
    await r.cerrar();
  });

  test('Wi-Fi: dos nodos reales por TCP', () async {
    final reloj = RelojFalso();
    final ana = await persona('Ana', reloj), beto = await persona('Beto', reloj);
    presentar(ana, beto);
    final ra = RedLocal(ana.red.idTemporal, anunciar: false), rb = RedLocal(beto.red.idTemporal, anunciar: false);
    ra.canales.listen(ana.red.agregarCanal);
    rb.canales.listen(beto.red.agregarCanal);
    await ra.iniciar(ModoEnergia.normal);
    await rb.iniciar(ModoEnergia.normal);
    await ra.conectarA('127.0.0.1', rb.puerto);
    final m = ana.enviarTexto('c:${beto.miId}', 'por Wi-Fi');
    await hasta(() => ana.mensaje(m.id)!.estado == EstadoMensaje.entregado, nodos: [ana, beto], motivo: 'tcp');
    expect(beto.mensajes('c:${ana.miId}').single.medio, 'wifi');
    await ra.detener();
    await rb.detener();
  });

  test('Wi-Fi: la app se niega a hablar con Internet', () async {
    final r = RedLocal(Uint8List(8), anunciar: false);
    for (final d in ['8.8.8.8', '172.32.0.1', '192.169.1.1', 'ejemplo.com']) {
      await expectLater(r.conectarA(d, 80), throwsFormatException, reason: d);
    }
  });
}
