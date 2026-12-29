/// Conversación cifrada entre dos personas. Une dos ideas públicas y estudiadas:
///  - X3DH: acordar un secreto aunque la otra persona esté apagada, usando su tarjeta de contacto.
///  - Double Ratchet con cabeceras cifradas: cada mensaje usa una clave nueva que se destruye al usarse.
/// Si roban el teléfono hoy, los mensajes interceptados ayer siguen sin poder leerse.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'identidad.dart';
import 'sodio.dart';

/// Resultado de cifrar: lo que viaja y el secreto que solo el destinatario podrá revelar como acuse.
class Sellado {
  const Sellado(this.carga, this.secretoAcuse);
  final Uint8List carga;
  final Uint8List secretoAcuse;
}

/// Resultado de descifrar.
class Abierto {
  const Abierto(this.claro, this.secretoAcuse);
  final Uint8List claro;
  final Uint8List secretoAcuse;
}

/// Clave de un mensaje que todavía no llega, guardada porque llegó otro posterior primero.
class _Saltada {
  _Saltada(this.cabecera, this.n, this.mensaje);
  final Uint8List cabecera;
  final int n;
  final Uint8List mensaje;
}

class Sesion {
  Sesion._();
  factory Sesion.leer(Uint8List b) => Sesion._().._cargar(b);

  static const _maxSalto = 1000;
  static const _maxGuardadas = 2000;
  static const largoSaludo = 84;
  static const _largoCabecera = 60;
  static const sobrecarga = 1 + _largoCabecera + Sodio.largoSello;
  static final Uint8List _nonceCero = Uint8List(Sodio.largoNonce);

  /// Identifica la sesión: huella de la clave efímera con la que empezó.
  late Uint8List id;

  /// Clave X25519 de la otra persona. Se compara siempre contra su tarjeta.
  late Uint8List dhAjena;

  late Uint8List _raiz;
  late ParClaves _propia;
  Uint8List? _cadenaEnvio, _cadenaRecibo, _cabEnvio, _cabRecibo;
  late Uint8List _cabEnvioSig, _cabReciboSig;
  int _nEnvio = 0, _nRecibo = 0, _nPrevio = 0;
  List<_Saltada> _saltadas = [];

  /// Presentación que acompaña a mis mensajes hasta que la otra persona contesta y prueba que ya tiene la sesión.
  Uint8List? _saludo;

  // ---------- Derivación de claves ----------

  static Uint8List _derivar(List<int> clave, String uso, [List<int> datos = const [], int n = 32]) =>
      Sodio.i.huella([...utf8.encode(uso), 0, ...datos], clave: clave, n: n);

  /// Avanza la clave raíz con un secreto nuevo: devuelve raíz, cadena y clave de la próxima cabecera.
  static (Uint8List, Uint8List, Uint8List) _avanzarRaiz(Uint8List raiz, Uint8List secreto) =>
      (_derivar(raiz, 'raiz', secreto), _derivar(raiz, 'cadena', secreto), _derivar(raiz, 'cabecera', secreto));

  static Uint8List _siguiente(Uint8List cadena) => _derivar(cadena, 'siguiente');
  static Uint8List _claveMensaje(Uint8List cadena) => _derivar(cadena, 'mensaje');
  static Uint8List _secretoAcuse(Uint8List mensaje) => _derivar(mensaje, 'acuse', const [], 16);
  static Uint8List _claveCifrado(Uint8List mensaje) => _derivar(mensaje, 'cifrado');

  static Uint8List _transcripcion(List<int> dhReceptor, List<int> preReceptor, List<int> efimera) =>
      Sodio.i.huella([...utf8.encode('synchronichat/sesion/1'), ...dhReceptor, ...preReceptor, ...efimera]);

  static Uint8List idDeEfimera(List<int> efimera) => Sodio.i.huella(efimera, n: 16);

  // ---------- Inicio de la conversación ----------

  /// Empieza una sesión con alguien usando su tarjeta. No hace falta que esté conectado.
  factory Sesion.iniciar(Identidad yo, Tarjeta ella) {
    final s = Sodio.i;
    final efimera = s.nuevoParDh();
    final a = s.acuerdo(efimera.secreta, ella.prePub);
    final b = s.acuerdo(efimera.secreta, ella.dhPub);
    final c = s.acuerdo(yo.dh.secreta, ella.prePub);
    final h = _transcripcion(ella.dhPub, ella.prePub, efimera.publica);
    // Mi clave pública viaja cifrada: quien intercepta el mensaje no sabe quién lo envía.
    final sobre = s.sellar(s.huella([...a, ...b], clave: h), _nonceCero, yo.dh.publica, h);
    final raiz = s.huella([...a, ...b, ...c, ...yo.dh.publica], clave: h);

    final r = Sesion._()
      ..id = idDeEfimera(efimera.publica)
      ..dhAjena = ella.dhPub
      .._propia = s.nuevoParDh()
      .._cabEnvio = _derivar(raiz, 'cabecera-a')
      .._cabReciboSig = _derivar(raiz, 'cabecera-b')
      .._saludo = unir([Preclave.idDePreclave(ella.prePub), efimera.publica, sobre]);
    final (raizNueva, cadena, cab) = _avanzarRaiz(_derivar(raiz, 'inicio'), s.acuerdo(r._propia.secreta, ella.prePub));
    return r
      .._raiz = raizNueva
      .._cadenaEnvio = cadena
      .._cabEnvioSig = cab;
  }

  /// Crea mi lado de la sesión a partir del primer mensaje recibido. Devuelve null si no es para mí.
  static Sesion? responder(Identidad yo, Preclave? Function(Uint8List id) buscarPreclave, Uint8List carga) {
    if (carga.length < sobrecarga + largoSaludo || carga[0] != 1) return null;
    final l = Lector(Uint8List.sublistView(carga, 1, 1 + largoSaludo));
    final pre = buscarPreclave(l.bytes(4));
    if (pre == null) return null;
    final efimera = l.bytes(32), sobre = l.bytes(48);
    final s = Sodio.i;
    final a = s.acuerdo(pre.par.secreta, efimera);
    final b = s.acuerdo(yo.dh.secreta, efimera);
    final h = _transcripcion(yo.dh.publica, pre.par.publica, efimera);
    final suya = s.abrir(s.huella([...a, ...b], clave: h), _nonceCero, sobre, h);
    if (suya == null) return null;
    final c = s.acuerdo(pre.par.secreta, suya);
    final raiz = s.huella([...a, ...b, ...c, ...suya], clave: h);
    return Sesion._()
      ..id = idDeEfimera(efimera)
      ..dhAjena = suya
      .._propia = pre.par
      .._raiz = _derivar(raiz, 'inicio')
      .._cabEnvioSig = _derivar(raiz, 'cabecera-b')
      .._cabReciboSig = _derivar(raiz, 'cabecera-a');
  }

  /// Id de la sesión que propone un primer mensaje, para saber si ya la tenemos.
  static Uint8List? idPropuesta(Uint8List carga) => carga.length >= sobrecarga + largoSaludo && carga[0] == 1
      ? idDeEfimera(Uint8List.sublistView(carga, 5, 37))
      : null;

  // ---------- Enviar ----------

  /// Falso si aún no hay clave de envío o si la cadena se agotó (el contador ocupa 2 bytes).
  bool get puedeEnviar => _cadenaEnvio != null && _nEnvio < 0xffff;

  Sellado sellar(List<int> claro) {
    final cadena = _cadenaEnvio;
    if (cadena == null) throw StateError('todavía no hay clave de envío');
    final mensaje = _claveMensaje(cadena);
    _cadenaEnvio = _siguiente(cadena);
    final cabecera =
        (Escritor()
              ..bytes(_propia.publica)
              ..u16(_nPrevio)
              ..u16(_nEnvio++))
            .listo();
    final prefijo = unir([
      [_saludo == null ? 2 : 1],
      ?_saludo,
      _sellarCabecera(_cabEnvio!, cabecera),
    ]);
    // El prefijo entra como dato protegido: si alguien lo altera, el mensaje no abre.
    final cuerpo = Sodio.i.sellar(_claveCifrado(mensaje), _nonceCero, claro, prefijo);
    return Sellado(unir([prefijo, cuerpo]), _secretoAcuse(mensaje));
  }

  static Uint8List _sellarCabecera(Uint8List clave, Uint8List cabecera) {
    final azar = Sodio.i.aleatorio(8);
    return unir([azar, Sodio.i.sellar(clave, _nonceDe(azar), cabecera)]);
  }

  static Uint8List _nonceDe(List<int> azar) => Uint8List(Sodio.largoNonce)..setAll(0, azar);

  static Uint8List? _abrirCabecera(Uint8List? clave, Uint8List cifrada) =>
      clave == null ? null : Sodio.i.abrir(clave, _nonceDe(cifrada.sublist(0, 8)), cifrada.sublist(8));

  // ---------- Recibir ----------

  /// Intenta abrir un mensaje. Si falla, la sesión queda exactamente como estaba.
  Abierto? abrir(Uint8List carga) {
    if (carga.length < sobrecarga || (carga[0] != 1 && carga[0] != 2)) return null;
    final inicio = carga[0] == 1 ? 1 + largoSaludo : 1;
    if (carga.length < inicio + _largoCabecera + Sodio.largoSello) return null;
    final cabecera = carga.sublist(inicio, inicio + _largoCabecera);
    final prefijo = carga.sublist(0, inicio + _largoCabecera);
    final cuerpo = carga.sublist(inicio + _largoCabecera);
    final foto = serializar();
    Abierto? r;
    try {
      r = _abrir(cabecera, prefijo, cuerpo);
    } on Exception {
      r = null;
    }
    if (r == null) {
      _cargar(foto);
    } else {
      _saludo = null;
    }
    return r;
  }

  Abierto? _abrir(Uint8List cabecera, Uint8List prefijo, Uint8List cuerpo) {
    final atrasado = _probarSaltadas(cabecera, prefijo, cuerpo);
    if (atrasado != null) return atrasado;
    var c = _abrirCabecera(_cabRecibo, cabecera);
    if (c == null) {
      c = _abrirCabecera(_cabReciboSig, cabecera);
      if (c == null) return null;
      final l = Lector(c);
      final claveNueva = l.bytes(32);
      if (!_guardarHasta(l.u16())) return null;
      _girar(claveNueva);
    }
    final n = (Lector(c)..bytes(34)).u16();
    if (n < _nRecibo || !_guardarHasta(n)) return null;
    final mensaje = _claveMensaje(_cadenaRecibo!);
    _cadenaRecibo = _siguiente(_cadenaRecibo!);
    _nRecibo++;
    return _abrirCuerpo(mensaje, prefijo, cuerpo);
  }

  static Abierto? _abrirCuerpo(Uint8List mensaje, Uint8List prefijo, Uint8List cuerpo) {
    final claro = Sodio.i.abrir(_claveCifrado(mensaje), _nonceCero, cuerpo, prefijo);
    return claro == null ? null : Abierto(claro, _secretoAcuse(mensaje));
  }

  /// Busca entre las claves guardadas de mensajes que llegaron en desorden.
  Abierto? _probarSaltadas(Uint8List cabecera, Uint8List prefijo, Uint8List cuerpo) {
    Uint8List? probada, c;
    for (final s in _saltadas) {
      if (!identical(s.cabecera, probada)) {
        probada = s.cabecera;
        c = _abrirCabecera(probada, cabecera);
      }
      if (c != null && (Lector(c)..bytes(34)).u16() == s.n) {
        final r = _abrirCuerpo(s.mensaje, prefijo, cuerpo);
        if (r != null) _saltadas.remove(s);
        return r;
      }
    }
    return null;
  }

  /// Guarda las claves de los mensajes que faltan antes del número [n]. Con tope, para que nadie agote la memoria.
  bool _guardarHasta(int n) {
    if (_cadenaRecibo == null) return true;
    if (n - _nRecibo > _maxSalto) return false;
    while (_nRecibo < n) {
      _saltadas.add(_Saltada(_cabRecibo!, _nRecibo, _claveMensaje(_cadenaRecibo!)));
      _cadenaRecibo = _siguiente(_cadenaRecibo!);
      _nRecibo++;
    }
    if (_saltadas.length > _maxGuardadas) _saltadas.removeRange(0, _saltadas.length - _maxGuardadas);
    return true;
  }

  /// Giro del trinquete: la otra persona mandó una clave nueva, así que renovamos todas las nuestras.
  void _girar(Uint8List claveNueva) {
    _nPrevio = _nEnvio;
    _nEnvio = 0;
    _nRecibo = 0;
    _cabEnvio = _cabEnvioSig;
    _cabRecibo = _cabReciboSig;
    final (raiz, recibo, cabRecibo) = _avanzarRaiz(_raiz, Sodio.i.acuerdo(_propia.secreta, claveNueva));
    _cadenaRecibo = recibo;
    _cabReciboSig = cabRecibo;
    _propia = Sodio.i.nuevoParDh();
    final (raizFinal, envio, cabEnvio) = _avanzarRaiz(raiz, Sodio.i.acuerdo(_propia.secreta, claveNueva));
    _raiz = raizFinal;
    _cadenaEnvio = envio;
    _cabEnvioSig = cabEnvio;
  }

  // ---------- Guardar y leer el estado ----------

  Uint8List serializar() {
    final e = Escritor()
      ..u8(1)
      ..bytes(id)
      ..bytes(dhAjena)
      ..bytes(_raiz)
      ..bytes(_propia.secreta)
      ..bytes(_propia.publica)
      ..bytes(_cabEnvioSig)
      ..bytes(_cabReciboSig)
      ..u16(_nEnvio)
      ..u16(_nRecibo)
      ..u16(_nPrevio);
    for (final o in [_cadenaEnvio, _cadenaRecibo, _cabEnvio, _cabRecibo, _saludo]) {
      e.conLargo(o ?? const []);
    }
    e.u16(_saltadas.length);
    for (final s in _saltadas) {
      e
        ..bytes(s.cabecera)
        ..u16(s.n)
        ..bytes(s.mensaje);
    }
    return e.listo();
  }

  void _cargar(Uint8List b) {
    final l = Lector(b);
    if (l.u8() != 1) throw const FormatoInvalido('versión de sesión desconocida');
    id = l.bytes(16);
    dhAjena = l.bytes(32);
    _raiz = l.bytes(32);
    _propia = ParClaves(l.bytes(32), l.bytes(32));
    _cabEnvioSig = l.bytes(32);
    _cabReciboSig = l.bytes(32);
    _nEnvio = l.u16();
    _nRecibo = l.u16();
    _nPrevio = l.u16();
    Uint8List? opcional() {
      final x = l.conLargo();
      return x.isEmpty ? null : x;
    }

    _cadenaEnvio = opcional();
    _cadenaRecibo = opcional();
    _cabEnvio = opcional();
    _cabRecibo = opcional();
    _saludo = opcional();
    Uint8List? anterior;
    _saltadas = [
      for (var i = l.u16(); i > 0; i--)
        () {
          final cab = l.bytes(32);
          // Reutiliza la misma lista si se repite la clave: así _probarSaltadas la prueba una sola vez.
          if (anterior == null || !_mismos(anterior!, cab)) anterior = cab;
          return _Saltada(anterior!, l.u16(), l.bytes(32));
        }(),
    ];
  }

  static bool _mismos(Uint8List a, Uint8List b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
