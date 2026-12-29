/// Puente con libsodium, la biblioteca de criptografía en C que hace todo el cifrado.
/// Synchronichat no inventa algoritmos: solo llama a funciones ya auditadas.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _P = Pointer<Uint8>;

/// Un par de claves: la secreta nunca sale del teléfono y la pública se comparte.
class ParClaves {
  const ParClaves(this.secreta, this.publica);
  final Uint8List secreta;
  final Uint8List publica;
}

/// Memoria nativa temporal. Al terminar se llena de ceros para no dejar claves regadas.
class _Zona {
  _Zona(this._borrar);
  final void Function(_P, int) _borrar;
  final List<(_P, int)> _usadas = [];

  _P vacia(int n) {
    final p = calloc<Uint8>(n == 0 ? 1 : n);
    _usadas.add((p, n));
    return p;
  }

  _P de(List<int> datos) => vacia(datos.length)..asTypedList(datos.length).setAll(0, datos);

  void cerrar() {
    for (final (p, n) in _usadas) {
      _borrar(p, n);
      calloc.free(p);
    }
  }
}

class Sodio {
  Sodio._(DynamicLibrary l)
      : _aleatorio = l.lookupFunction<Void Function(_P, Size), void Function(_P, int)>('randombytes_buf'),
        _cero = l.lookupFunction<Void Function(_P, Size), void Function(_P, int)>('sodium_memzero'),
        _comparar = l.lookupFunction<Int Function(_P, _P, Size), int Function(_P, _P, int)>('sodium_memcmp'),
        _hash = l.lookupFunction<Int Function(_P, Size, _P, Uint64, _P, Size),
            int Function(_P, int, _P, int, _P, int)>('crypto_generichash'),
        _parFirma = l.lookupFunction<Int Function(_P, _P), int Function(_P, _P)>('crypto_sign_keypair'),
        _firmar = l.lookupFunction<Int Function(_P, Pointer<Uint64>, _P, Uint64, _P),
            int Function(_P, Pointer<Uint64>, _P, int, _P)>('crypto_sign_detached'),
        _verificar = l.lookupFunction<Int Function(_P, _P, Uint64, _P), int Function(_P, _P, int, _P)>(
            'crypto_sign_verify_detached'),
        _base = l.lookupFunction<Int Function(_P, _P), int Function(_P, _P)>('crypto_scalarmult_base'),
        _mult = l.lookupFunction<Int Function(_P, _P, _P), int Function(_P, _P, _P)>('crypto_scalarmult'),
        _sellar = l.lookupFunction<
            Int Function(_P, Pointer<Uint64>, _P, Uint64, _P, Uint64, _P, _P, _P),
            int Function(_P, Pointer<Uint64>, _P, int, _P, int, _P, _P,
                _P)>('crypto_aead_xchacha20poly1305_ietf_encrypt'),
        _abrir = l.lookupFunction<
            Int Function(_P, Pointer<Uint64>, _P, _P, Uint64, _P, Uint64, _P, _P),
            int Function(_P, Pointer<Uint64>, _P, _P, int, _P, int, _P,
                _P)>('crypto_aead_xchacha20poly1305_ietf_decrypt'),
        _clave = l.lookupFunction<
            Int Function(_P, Uint64, _P, Uint64, _P, Uint64, Size, Int),
            int Function(_P, int, _P, int, _P, int, int, int)>('crypto_pwhash') {
    final iniciar = l.lookupFunction<Int Function(), int Function()>('sodium_init');
    if (iniciar() < 0) throw StateError('libsodium no pudo iniciar');
  }

  /// Única copia compartida por toda la app.
  static final Sodio i = Sodio._(_cargar());

  static DynamicLibrary _cargar() {
    final ruta = Platform.environment['SODIO_RUTA'];
    final nombres = [
      ?ruta,
      if (Platform.isWindows) ...['herramientas/libsodium.dll', 'libsodium.dll'],
      if (!Platform.isWindows) ...['libsodium.so', 'libsodium.so.26', 'libsodium.so.23'],
    ];
    for (final n in nombres) {
      try {
        return DynamicLibrary.open(n);
      } on ArgumentError {
        continue;
      }
    }
    throw StateError('Falta libsodium. Busqué: ${nombres.join(', ')}');
  }

  final void Function(_P, int) _aleatorio;
  final void Function(_P, int) _cero;
  final int Function(_P, _P, int) _comparar;
  final int Function(_P, int, _P, int, _P, int) _hash;
  final int Function(_P, _P) _parFirma;
  final int Function(_P, Pointer<Uint64>, _P, int, _P) _firmar;
  final int Function(_P, _P, int, _P) _verificar;
  final int Function(_P, _P) _base;
  final int Function(_P, _P, _P) _mult;
  final int Function(_P, Pointer<Uint64>, _P, int, _P, int, _P, _P, _P) _sellar;
  final int Function(_P, Pointer<Uint64>, _P, _P, int, _P, int, _P, _P) _abrir;
  final int Function(_P, int, _P, int, _P, int, int, int) _clave;

  static const largoSello = 16;
  static const largoNonce = 24;

  T _con<T>(T Function(_Zona z) f) {
    final z = _Zona(_cero);
    try {
      return f(z);
    } finally {
      z.cerrar();
    }
  }

  static Uint8List _copia(_P p, int n) => Uint8List.fromList(p.asTypedList(n));

  /// Bytes al azar del generador seguro del sistema.
  Uint8List aleatorio(int n) => _con((z) {
        final p = z.vacia(n);
        _aleatorio(p, n);
        return _copia(p, n);
      });

  /// Compara sin revelar por el tiempo en qué byte difieren.
  bool iguales(List<int> a, List<int> b) =>
      a.length == b.length && _con((z) => _comparar(z.de(a), z.de(b), a.length) == 0);

  /// Huella BLAKE2b de 16 a 64 bytes. Si se pide menos, se recorta. Con [clave] sirve para derivar claves.
  Uint8List huella(List<int> datos, {List<int> clave = const [], int n = 32}) => _con((z) {
        final largo = n < 16 ? 16 : n;
        final s = z.vacia(largo);
        final r = _hash(s, largo, z.de(datos), datos.length, clave.isEmpty ? nullptr : z.de(clave), clave.length);
        if (r != 0) throw StateError('BLAKE2b falló');
        return _copia(s, n);
      });

  /// Par de claves Ed25519, para firmar.
  ParClaves nuevoParFirma() => _con((z) {
        final pub = z.vacia(32), sec = z.vacia(64);
        _parFirma(pub, sec);
        return ParClaves(_copia(sec, 64), _copia(pub, 32));
      });

  Uint8List firmar(List<int> datos, Uint8List secreta) => _con((z) {
        final f = z.vacia(64);
        _firmar(f, nullptr, z.de(datos), datos.length, z.de(secreta));
        return _copia(f, 64);
      });

  bool firmaValida(List<int> firma, List<int> datos, List<int> publica) =>
      firma.length == 64 &&
      publica.length == 32 &&
      _con((z) => _verificar(z.de(firma), z.de(datos), datos.length, z.de(publica)) == 0);

  /// Par de claves X25519, para acordar secretos.
  ParClaves nuevoParDh() => _con((z) {
        final sec = z.de(aleatorio(32)), pub = z.vacia(32);
        _base(pub, sec);
        return ParClaves(_copia(sec, 32), _copia(pub, 32));
      });

  /// Secreto compartido entre mi clave secreta y la clave pública de la otra persona.
  Uint8List acuerdo(Uint8List miSecreta, Uint8List suPublica) => _con((z) {
        final s = z.vacia(32);
        if (_mult(s, z.de(miSecreta), z.de(suPublica)) != 0) throw const FormatException('clave pública débil');
        return _copia(s, 32);
      });

  /// Cifra y sella con XChaCha20-Poly1305. [extra] viaja a la vista pero protegido contra cambios.
  Uint8List sellar(Uint8List clave, Uint8List nonce, List<int> claro, [List<int> extra = const []]) => _con((z) {
        final s = z.vacia(claro.length + largoSello);
        _sellar(s, nullptr, z.de(claro), claro.length, z.de(extra), extra.length, nullptr, z.de(nonce), z.de(clave));
        return _copia(s, claro.length + largoSello);
      });

  /// Descifra. Devuelve null si la clave no es la correcta o si alguien cambió un solo bit.
  Uint8List? abrir(Uint8List clave, Uint8List nonce, List<int> cifrado, [List<int> extra = const []]) {
    if (cifrado.length < largoSello) return null;
    return _con((z) {
      final n = cifrado.length - largoSello;
      final s = z.vacia(n);
      final r = _abrir(
          s, nullptr, nullptr, z.de(cifrado), cifrado.length, z.de(extra), extra.length, z.de(nonce), z.de(clave));
      return r == 0 ? _copia(s, n) : null;
    });
  }

  /// Argon2id: convierte una contraseña en clave gastando 64 MB de memoria, para frenar a quien prueba millones.
  Uint8List claveDe(List<int> secreto, List<int> sal, {int n = 32}) => _con((z) {
        final s = z.vacia(n);
        final r = _clave(s, n, z.de(secreto), secreto.length, z.de(sal), 3, 64 * 1024 * 1024, 2);
        if (r != 0) throw StateError('Argon2id no tuvo memoria suficiente');
        return _copia(s, n);
      });
}
