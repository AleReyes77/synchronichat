import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:synchronichat/nucleo/bytes.dart';
import 'package:synchronichat/nucleo/identidad.dart';
import 'package:synchronichat/nucleo/sesion.dart';
import 'package:synchronichat/nucleo/sodio.dart';

Uint8List _t(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  final s = Sodio.i;

  group('Algoritmos contra los resultados oficiales publicados', () {
    test('BLAKE2b (RFC 7693)', () {
      expect(
        aHex(s.huella(_t('abc'), n: 64)),
        'ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1'
        '7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923',
      );
    });

    test('X25519 (RFC 7748)', () {
      final secreto = s.acuerdo(
        deHex('5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb'),
        deHex('8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a'),
      );
      expect(aHex(secreto), '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742');
    });

    test('Ed25519 (RFC 8032)', () {
      const publica = 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a';
      final secreta = deHex('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60$publica');
      const firma =
          'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155'
          '5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b';
      expect(aHex(s.firmar(const [], secreta)), firma);
      expect(s.firmaValida(deHex(firma), const [], deHex(publica)), isTrue);
      expect(s.firmaValida(deHex(firma), const [1], deHex(publica)), isFalse);
    });

    test('XChaCha20-Poly1305 (borrador del IRTF)', () {
      final c = s.sellar(
        deHex('808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f'),
        deHex('404142434445464748494a4b4c4d4e4f5051525354555657'),
        _t(
          "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, "
          'sunscreen would be it.',
        ),
        deHex('50515253c0c1c2c3c4c5c6c7'),
      );
      expect(aHex(c.sublist(c.length - 16)), 'c0875924c1c7987947deafd8780acf49');
    });
  });

  test('una clave pública débil se rechaza', () {
    expect(() => s.acuerdo(s.aleatorio(32), Uint8List(32)), throwsFormatException);
  });

  group('Identidad', () {
    final ana = Identidad.nueva('Ana'), pre = Preclave.nueva(DateTime.utc(2026, 6));

    test('la tarjeta sobrevive al QR y nadie puede cambiarle un byte', () {
      final t = Tarjeta.crear(ana, pre);
      expect(Tarjeta.deQr(t.qr).idHex, t.idHex);
      expect(t.idHex, aHex(ana.id));
      for (var i = 0; i < t.bytes.length; i++) {
        final falsa = Uint8List.fromList(t.bytes)..[i] ^= 1;
        expect(() => Tarjeta.leer(falsa), throwsA(isA<FormatoInvalido>()), reason: 'byte $i');
      }
    });

    test('un QR cualquiera no rompe la app', () {
      for (final q in ['', 'https://ejemplo.com', 'synchronichat:1:', 'synchronichat:1:@@@', 'synchronichat:1:AAAA']) {
        expect(() => Tarjeta.deQr(q), throwsA(isA<FormatoInvalido>()), reason: q);
      }
    });

    test('las 4 palabras son estables, distintas por persona y toleran tildes', () {
      final a = cuatroPalabras(ana.firma.publica, ana.dh.publica);
      final otra = Identidad.nueva('Ana');
      expect(a, hasLength(4));
      expect(cuatroPalabras(ana.firma.publica, ana.dh.publica), a);
      expect(cuatroPalabras(otra.firma.publica, otra.dh.publica), isNot(a));
      expect(mismasPalabras('  ${a.join(' - ').toUpperCase()} ', a), isTrue);
      expect(mismasPalabras(a.reversed.join(' '), a), isFalse);
      expect(mismasPalabras('cámara árbol', ['camara', 'arbol', 'x', 'y']), isFalse);
    });

    test('los nombres no pueden esconder caracteres invisibles', () {
      expect(limpiarNombre('A\u202Ena\u200B\n  Paz'), 'Ana Paz');
      expect(limpiarNombre('x' * 100), hasLength(24));
    });
  });

  group('Sesión (X3DH + Double Ratchet)', () {
    late Identidad ana, beto;
    late Preclave pre;
    late Sesion a;
    late Sesion b;

    Uint8List decir(Sesion quien, String texto) => quien.sellar(_t(texto)).carga;
    String? oir(Sesion quien, Uint8List carga) {
      final r = quien.abrir(carga);
      return r == null ? null : utf8.decode(r.claro);
    }

    setUp(() {
      ana = Identidad.nueva('Ana');
      beto = Identidad.nueva('Beto');
      pre = Preclave.nueva(DateTime.utc(2026, 6));
      a = Sesion.iniciar(ana, Tarjeta.crear(beto, pre));
      final primero = decir(a, 'hola');
      b = Sesion.responder(beto, (id) => aHex(id) == aHex(pre.id) ? pre : null, primero)!;
      expect(oir(b, primero), 'hola');
    });

    test('ida y vuelta, y cada lado sabe con quién habla', () {
      expect(aHex(b.dhAjena), aHex(ana.dh.publica));
      expect(aHex(a.id), aHex(b.id));
      for (var i = 0; i < 20; i++) {
        expect(oir(a, decir(b, 'b$i')), 'b$i');
        expect(oir(b, decir(a, 'a$i')), 'a$i');
      }
    });

    test('los mensajes pueden llegar en cualquier orden', () {
      final azar = Random(7);
      for (var vuelta = 0; vuelta < 5; vuelta++) {
        final cartas = [for (var i = 0; i < 40; i++) (decir(a, '$vuelta-$i'), '$vuelta-$i')]..shuffle(azar);
        for (final (carga, texto) in cartas) {
          expect(oir(b, carga), texto);
        }
        expect(oir(a, decir(b, 'ok')), 'ok');
      }
    });

    test('un mensaje de una etapa anterior todavía abre después de girar las claves', () {
      final tarde = decir(a, 'tarde');
      expect(oir(b, decir(a, 'antes')), 'antes');
      expect(oir(a, decir(b, 'x')), 'x');
      expect(oir(b, decir(a, 'y')), 'y');
      expect(oir(b, tarde), 'tarde');
    });

    test('un mensaje repetido se rechaza', () {
      final carga = decir(a, 'una vez');
      expect(oir(b, carga), 'una vez');
      expect(oir(b, carga), isNull);
    });

    test('un solo bit cambiado lo invalida, y el original sigue abriendo', () {
      final carga = decir(a, 'intacto');
      for (var i = 0; i < carga.length; i++) {
        expect(oir(b, Uint8List.fromList(carga)..[i] ^= 0x10), isNull, reason: 'byte $i');
      }
      expect(oir(b, carga), 'intacto');
    });

    test('quien no es el destinatario no puede abrir', () {
      final intruso = Identidad.nueva('Intruso');
      final carga = Sesion.iniciar(ana, Tarjeta.crear(beto, pre)).sellar(_t('secreto')).carga;
      expect(Sesion.responder(intruso, (_) => pre, carga), isNull);
    });

    test('robar las claves de hoy no abre los mensajes de ayer', () {
      final ayer = decir(a, 'ayer');
      expect(oir(b, ayer), 'ayer');
      expect(oir(a, decir(b, 'giro')), 'giro');
      expect(oir(b, decir(a, 'hoy')), 'hoy');
      final robada = Sesion.leer(b.serializar());
      expect(oir(robada, ayer), isNull);
    });

    test('el estado guardado en disco continúa la conversación', () {
      final pendiente = decir(a, 'uno');
      expect(oir(b, decir(a, 'dos')), 'dos');
      final a2 = Sesion.leer(a.serializar()), b2 = Sesion.leer(b.serializar());
      expect(oir(b2, pendiente), 'uno');
      expect(oir(a2, decir(b2, 'tres')), 'tres');
      expect(oir(b2, decir(a2, 'cuatro')), 'cuatro');
    });

    test('el acuse que calcula quien recibe es el mismo que esperaba quien envió', () {
      final sellado = a.sellar(_t('x'));
      expect(b.abrir(sellado.carga)!.secretoAcuse, sellado.secretoAcuse);
    });

    test('nadie puede pedir que se guarden millones de claves', () {
      for (var i = 0; i < 1100; i++) {
        decir(a, 'perdido');
      }
      expect(oir(b, decir(a, 'lejos')), isNull);
    });
  });
}
