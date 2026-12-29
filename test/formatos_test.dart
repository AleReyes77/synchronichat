import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:synchronichat/nucleo/almacen.dart';
import 'package:synchronichat/nucleo/bytes.dart';
import 'package:synchronichat/nucleo/compresion.dart';
import 'package:synchronichat/nucleo/contenido.dart';
import 'package:synchronichat/nucleo/enrutador.dart';
import 'package:synchronichat/nucleo/motor_conectividad.dart';
import 'package:synchronichat/nucleo/paquete.dart';
import 'package:synchronichat/nucleo/sodio.dart';
import 'package:synchronichat/nucleo/transporte.dart';

Paquete _paquete({int saltos = 10, int copias = 8, int horas = 24, DateTime? creado}) => Paquete(
  tipo: TipoPaquete.directo,
  prioridad: Prioridad.alta,
  creadoMin: Paquete.minutoDe(creado ?? DateTime.utc(2026, 6)),
  horas: horas,
  pista: Uint8List(8),
  acuse: Uint8List(8),
  carga: Uint8List.fromList([1, 2, 3]),
  saltos: saltos,
  copias: copias,
);

void main() {
  group('Compresión', () {
    test('todo texto vuelve igual', () {
      for (final t in ['', 'a', 'Hola', 'El puente está bloqueado', '👩‍🚒 ñandú ¿sí?', 'x' * 5000]) {
        expect(descomprimirTexto(comprimirTexto(t)), t);
      }
    });

    test('un aviso típico ocupa menos de la mitad', () {
      const t = 'El puente está bloqueado, necesitamos medicinas, voy camino a las coordenadas indicadas';
      expect(comprimirTexto(t).length, lessThan(t.length ~/ 2));
    });

    test('una bomba de compresión se corta', () {
      // El mismo formato que usa la app, pero escrito a mano con 5 MB de ceros adentro.
      final bomba = ZLibCodec(raw: true, level: 9).encode(Uint8List(5000000));
      expect(
        () => descomprimirTexto(
          unir([
            const [1],
            bomba,
          ]),
        ),
        throwsA(isA<FormatoInvalido>()),
      );
    });

    test('la ubicación cabe en 8 bytes con error menor a 1,2 metros', () {
      final azar = Random(3);
      for (var i = 0; i < 2000; i++) {
        final u = Ubicacion(
          azar.nextDouble() * 180 - 90,
          azar.nextDouble() * 360 - 180,
          precision: 7,
          bateria: .4,
          nota: 1,
        );
        final b = u.comprimir(), v = Ubicacion.descomprimir(b);
        expect(b, hasLength(8));
        expect((v.latitud - u.latitud).abs(), lessThan(.0000051));
        expect((v.longitud - u.longitud).abs(), lessThan(.0000051));
        expect([v.precision, v.nota], [8, 1]);
        expect(v.bateria, closeTo(.4, .04));
      }
    });
  });

  group('Contenido', () {
    test('ida y vuelta con grupo y duración', () {
      final c = Contenido(
        Tipo.texto,
        Uint8List(8),
        99,
        Uint8List.fromList([5]),
        grupo: Uint8List.fromList(List.filled(8, 7)),
        duracion: 60,
        saltosInicio: 17,
      );
      final d = Contenido.leer(c.serializar());
      expect(
        [d.tipo, d.creado, d.cuerpo, d.grupo, d.duracion, d.saltosInicio],
        [
          Tipo.texto,
          99,
          [5],
          List.filled(8, 7),
          60,
          17,
        ],
      );
    });

    test('mensajes de distinto largo pesan lo mismo', () {
      expect(rellenar(Uint8List(3)).length, rellenar(Uint8List(40)).length);
      for (final n in [0, 1, 47, 48, 8191, 8240, 9000]) {
        expect(quitarRelleno(rellenar(Uint8List(n))), hasLength(n));
      }
    });
  });

  group('Paquete', () {
    test('ida y vuelta, y el nombre no depende de saltos ni copias', () {
      final p = _paquete(), q = Paquete.leer(p.serializar());
      expect(q.idHex, p.idHex);
      expect(q.con(saltos: 1, copias: 1).idHex, p.idHex);
      expect(_paquete(horas: 25).idHex, isNot(p.idHex));
    });

    test('caduca, y no acepta fechas del futuro', () {
      final p = _paquete(horas: 2), t = DateTime.utc(2026, 6);
      expect(p.vigente(t), isTrue);
      expect(p.vigente(t.add(const Duration(hours: 3))), isFalse);
      expect(p.vigente(t.subtract(const Duration(days: 2))), isFalse);
      expect(_paquete(horas: 200).vigente(t), isFalse);
    });

    test('basura al azar nunca hace caer la app', () {
      final azar = Random(5);
      for (var i = 0; i < 3000; i++) {
        final b = Uint8List.fromList([for (var n = azar.nextInt(200); n > 0; n--) azar.nextInt(256)]);
        for (final f in <void Function()>[() => Paquete.leer(b), () => Contenido.leer(b), () => descomprimirTexto(b)]) {
          try {
            f();
          } on FormatoInvalido {
            continue;
          }
        }
      }
    });
  });

  test('el límite de velocidad frena una avalancha y luego se recupera', () {
    final c = Cubo(10, 1), t = DateTime.utc(2026);
    expect([for (var i = 0; i < 15; i++) c.tomar(1, t)].where((x) => x), hasLength(10));
    expect(c.tomar(1, t.add(const Duration(seconds: 3))), isTrue);
  });

  group('Motor de conectividad', () {
    test('prefiere Wi-Fi para lo pesado y cuida la batería', () {
      double nota(Medio m, int tamano, {double bateria = 1}) =>
          puntuar(m, tamano: tamano, fiabilidad: .8, demora: .1, bateria: bateria);
      expect(nota(Medio.wifi, 100000), greaterThan(nota(Medio.bluetooth, 100000)));
      expect(nota(Medio.bluetooth, 200, bateria: .1), greaterThan(nota(Medio.wifi, 200, bateria: .1)));
    });

    test('la radio se reserva para lo corto, y para emergencias siempre', () {
      bool radio(int n, Prioridad p, {bool ruta = false, double bateria = 1}) =>
          convieneRadio(tamano: n, maximo: 480, prioridad: p, hayRutaDirecta: ruta, bateria: bateria);
      expect(radio(300, Prioridad.normal), isTrue);
      expect(radio(300, Prioridad.normal, ruta: true), isFalse);
      expect(radio(300, Prioridad.critica, ruta: true), isTrue);
      expect(radio(300, Prioridad.normal, bateria: .05), isFalse);
      expect(radio(5000, Prioridad.critica), isFalse);
    });
  });

  group('Base de datos', () {
    late Directory carpeta;
    setUp(() => carpeta = Directory.systemTemp.createTempSync('synchro'));
    tearDown(() => carpeta.deleteSync(recursive: true));

    test('el archivo en disco es ruido y solo abre con su clave', () {
      final ruta = '${carpeta.path}/a.db', clave = Sodio.i.aleatorio(32);
      Almacen.abrir(ruta, clave)
        ..ponerAjuste('nota', Uint8List.fromList('TEXTO MUY SECRETO'.codeUnits))
        ..cerrar();
      final crudo = File(ruta).readAsBytesSync();
      expect(String.fromCharCodes(crudo.take(15)), isNot('SQLite format 3'));
      expect(String.fromCharCodes(crudo), isNot(contains('MUY SECRETO')));

      final otra = Almacen.abrir(ruta, clave);
      expect(String.fromCharCodes(otra.ajuste('nota')!), 'TEXTO MUY SECRETO');
      otra.cerrar();
      expect(() => Almacen.abrir(ruta, Sodio.i.aleatorio(32)), throwsA(isA<Exception>()));
    });

    test('un vecino no puede llenar el buzón', () {
      final a = Almacen.enMemoria(), grande = Uint8List(1024 * 1024);
      final entran = [
        for (var i = 0; i < 8; i++)
          a.guardarPaquete('p$i', grande, propio: false, copias: 1, prioridad: 0, vence: 9, ahora: i, de: 'pesado'),
      ];
      expect(entran.where((x) => x), hasLength(4));
      a.cerrar();
    });
  });
}
