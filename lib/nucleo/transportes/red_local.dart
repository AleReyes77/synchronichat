/// Comunicación por Wi-Fi sin Internet: un router sin servicio, el punto de acceso de un teléfono
/// o un grupo Wi-Fi Direct. Los teléfonos se anuncian solos y se conectan entre sí.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../bytes.dart';
import '../transporte.dart';

/// Solo se aceptan direcciones de redes locales: la app nunca habla con Internet.
bool esDireccionLocal(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv6) return b[0] & 0xfe == 0xfc;
  return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] < 32) || (b[0] == 192 && b[1] == 168);
}

class CanalTcp extends Canal {
  CanalTcp(this._socket) {
    _socket.setOption(SocketOption.tcpNoDelay, true);
    // Un corte de conexión llega por la entrada; aquí solo se evita un error sin dueño.
    unawaited(_socket.done.then((_) {}, onError: (_) {}));
  }
  final Socket _socket;

  @override
  Medio get medio => Medio.wifi;
  @override
  Stream<Uint8List> get entrada => _socket;
  @override
  void enviar(Uint8List datos) => _socket.add(datos);
  @override
  Future<void> cerrar() async => _socket.destroy();
}

class RedLocal implements Transporte {
  RedLocal(this.idTemporal, {this.puertoAviso = 47475, this.puertoFijo = 0, this.anunciar = true, this.yaConectado});

  final Uint8List idTemporal;
  final int puertoAviso;

  /// Cero deja que el sistema elija un puerto libre.
  final int puertoFijo;
  final bool anunciar;

  /// Responde si ya hay una conexión Wi-Fi con ese vecino, para no abrir otra.
  final bool Function(String idVecino)? yaConectado;
  static final Uint8List _firma = Uint8List.fromList(ascii.encode('SYNA'));
  static final InternetAddress _grupo = InternetAddress('239.77.83.67');
  static const _maxConexiones = 24;

  final StreamController<Canal> _canales = StreamController.broadcast();
  final Map<String, DateTime> _intentos = {};
  ServerSocket? _servidor;
  RawDatagramSocket? _aviso;
  Timer? _reloj;
  int _conexiones = 0;

  @override
  Medio get medio => Medio.wifi;
  @override
  bool get activo => _servidor != null;
  @override
  Stream<Canal> get canales => _canales.stream;
  @override
  String get estado => activo ? 'Buscando en la red local · puerto $puerto' : 'Apagado';
  int get puerto => _servidor?.port ?? 0;

  @override
  Future<void> iniciar(ModoEnergia modo) async {
    await detener();
    final s = _servidor = await ServerSocket.bind(InternetAddress.anyIPv4, puertoFijo);
    s.listen(_abierto, onError: (_) {});
    if (!anunciar) return;
    final u = _aviso = await RawDatagramSocket.bind(InternetAddress.anyIPv4, puertoAviso, reuseAddress: true);
    u
      ..broadcastEnabled = true
      ..listen((e) {
        if (e != RawSocketEvent.read) return;
        for (var d = u.receive(); d != null; d = u.receive()) {
          _oido(d);
        }
      }, onError: (_) {});
    try {
      u.joinMulticast(_grupo);
    } on OSError catch (_) {
      // Hay redes que no lo permiten: queda el aviso por difusión.
    }
    final cada = switch (modo) {
      ModoEnergia.ahorro => 20,
      ModoEnergia.normal => 6,
      ModoEnergia.emergencia => 3,
    };
    _reloj = Timer.periodic(Duration(seconds: cada), (_) => unawaited(_avisar()));
    await _avisar();
  }

  /// "Aquí estoy": un aviso de 14 bytes sin nombre ni datos personales.
  Future<void> _avisar() async {
    final u = _aviso;
    if (u == null) return;
    final datos =
        (Escritor()
              ..bytes(_firma)
              ..bytes(idTemporal)
              ..u16(puerto))
            .listo();
    final destinos = {_grupo.address, '255.255.255.255'};
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses.where(esDireccionLocal)) {
          final b = a.rawAddress;
          destinos.add('${b[0]}.${b[1]}.${b[2]}.255');
        }
      }
    } on SocketException {
      return;
    }
    for (final d in destinos) {
      try {
        u.send(datos, InternetAddress(d), puertoAviso);
      } on SocketException {
        continue;
      }
    }
  }

  void _oido(Datagram d) {
    if (d.data.length != 14 || !esDireccionLocal(d.address)) return;
    final l = Lector(d.data);
    if (aHex(l.bytes(4)) != aHex(_firma)) return;
    final suyo = aHex(l.bytes(8)), mio = aHex(idTemporal);
    if (suyo == mio || (yaConectado?.call(suyo) ?? false)) return;
    final ahora = DateTime.now();
    final ultimo = _intentos[suyo];
    // Solo uno de los dos llama, para no abrir dos conexiones. El otro espera y llama si en 20 s no pasó nada.
    final espera = mio.compareTo(suyo) < 0 ? 0 : 20;
    if (ultimo == null) {
      _intentos[suyo] = ahora.subtract(Duration(seconds: 60 - espera));
      if (espera > 0) return;
    } else if (ahora.difference(ultimo).inSeconds < 60) {
      return;
    }
    _intentos[suyo] = ahora;
    if (_intentos.length > 500) _intentos.clear();
    unawaited(conectarA(d.address.address, l.u16()).then((_) {}, onError: (_) {}));
  }

  /// Conexión manual, útil cuando la red bloquea los avisos.
  Future<void> conectarA(String direccion, int puerto) async {
    final a = InternetAddress.tryParse(direccion.trim());
    if (a == null || !esDireccionLocal(a)) throw const FormatException('Solo se permiten direcciones de red local.');
    _abierto(await Socket.connect(a, puerto, timeout: const Duration(seconds: 6)));
  }

  void _abierto(Socket s) {
    if (_conexiones >= _maxConexiones || !esDireccionLocal(s.remoteAddress)) {
      s.destroy();
      return;
    }
    _conexiones++;
    unawaited(s.done.then((_) => _conexiones--, onError: (_) => _conexiones--));
    _canales.add(CanalTcp(s));
  }

  /// Direcciones de este aparato, para dictarlas en la conexión manual.
  Future<List<String>> misDirecciones() async => [
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
      for (final a in i.addresses.where((a) => esDireccionLocal(a) && !a.isLoopback)) '${a.address}:$puerto',
  ];

  @override
  Future<void> detener() async {
    _reloj?.cancel();
    _aviso?.close();
    await _servidor?.close();
    _aviso = null;
    _servidor = null;
    _intentos.clear();
  }
}
