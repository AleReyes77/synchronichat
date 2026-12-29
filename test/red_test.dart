import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:synchronichat/nucleo/compresion.dart';
import 'package:synchronichat/nucleo/contenido.dart';
import 'package:synchronichat/nucleo/identidad.dart';
import 'package:synchronichat/nucleo/modelos.dart';
import 'package:synchronichat/nucleo/nodo.dart';
import 'package:synchronichat/nucleo/paquete.dart';
import 'package:synchronichat/nucleo/sesion.dart';
import 'package:synchronichat/nucleo/sodio.dart';
import 'package:synchronichat/nucleo/transporte.dart';

import 'apoyo.dart';

void main() {
  late RelojFalso reloj;
  late Nodo ana, beto, caro, dani;

  setUp(() async {
    reloj = RelojFalso();
    ana = await persona('Ana', reloj);
    beto = await persona('Beto', reloj);
    caro = await persona('Caro', reloj);
    dani = await persona('Dani', reloj);
  });
  tearDown(cerrarPersonas);

  String chat(Nodo n) => 'c:${n.miId}';
  List<String> textos(Nodo n, Nodo de) => [for (final m in n.mensajes(chat(de))) m.texto];
  EstadoMensaje estado(Nodo n, Mensaje m) => n.mensaje(m.id)!.estado;

  test('dos teléfonos juntos: el mensaje llega y vuelve la confirmación', () async {
    presentar(ana, beto);
    acercar(ana, beto);
    final m = ana.enviarTexto(chat(beto), 'Hola Beto');
    expect(estado(ana, m), EstadoMensaje.pendiente);
    await hasta(() => estado(ana, m) == EstadoMensaje.entregado, nodos: [ana, beto], motivo: 'entrega');
    final r = beto.mensajes(chat(ana)).single;
    expect([r.texto, r.medio, r.saltos], ['Hola Beto', 'bluetooth', 1]);
  });

  test('una solicitud: quien no me conoce debe aceptarme', () async {
    ana.agregarContacto(beto.miTarjeta, enPersona: true);
    acercar(ana, beto);
    ana.enviarTexto(chat(beto), 'Soy Ana');
    await hasta(() => textos(beto, ana).isNotEmpty, nodos: [ana, beto], motivo: 'solicitud');
    final c = beto.contactos[ana.miId]!;
    expect([c.estado, c.verificado, c.nombre], [EstadoContacto.solicitud, false, 'Ana']);
  });

  test('un desconocido no puede llenar el teléfono de mensajes', () async {
    ana.agregarContacto(beto.miTarjeta, enPersona: true);
    acercar(ana, beto);
    for (var i = 0; i < Nodo.maxMensajesSolicitud + 10; i++) {
      ana.enviarTexto(chat(beto), 'Mensaje $i');
    }
    await hasta(() => textos(beto, ana).length >= Nodo.maxMensajesSolicitud, nodos: [ana, beto], motivo: 'tope');
    await reposar([ana, beto]);
    expect(textos(beto, ana), hasLength(Nodo.maxMensajesSolicitud));
  });

  test('muchas identidades falsas que no se presentan tampoco lo llenan', () async {
    acercar(ana, beto);
    final minuto = Paquete.minutoDe(reloj.leer());
    for (var i = 0; i < Nodo.maxSolicitudes + 5; i++) {
      final falsa = Sesion.iniciar(Identidad.nueva('Falsa $i'), beto.miTarjeta);
      final sellado = falsa.sellar(Contenido(Tipo.texto, Uint8List(8), 0, comprimirTexto('x')).serializar());
      ana.red.enviarPropio(
        Paquete(
          tipo: TipoPaquete.directo,
          prioridad: Prioridad.normal,
          creadoMin: minuto,
          horas: 1,
          pista: Paquete.pistaDe(beto.yo!.dh.publica, minuto ~/ 1440),
          acuse: Paquete.huellaAcuse(sellado.secretoAcuse),
          carga: sellado.carga,
        ),
      );
    }
    int sesiones() => beto.almacen.bd.select('SELECT COUNT(*) AS n FROM sesiones').first['n'] as int;
    await hasta(() => sesiones() >= Nodo.maxSolicitudes, nodos: [ana, beto], motivo: 'tope de identidades');
    await reposar([ana, beto]);
    expect(sesiones(), Nodo.maxSolicitudes);
  });

  test('cadena A-B-C-D: llega aunque A y D nunca se vean, y nadie en medio puede leerlo', () async {
    presentar(ana, dani);
    final aire = acercar(ana, beto);
    acercar(beto, caro);
    acercar(caro, dani);
    final todos = [ana, beto, caro, dani];
    final m = ana.enviarTexto(chat(dani), 'TEXTO CONFIDENCIAL');
    await hasta(() => estado(ana, m) == EstadoMensaje.entregado, nodos: todos, motivo: 'cadena');
    expect(dani.mensajes(chat(ana)).single.saltos, 3);
    for (final medio in [beto, caro]) {
      expect(medio.almacen.bd.select('SELECT * FROM mensajes'), isEmpty);
      expect(medio.contactos, isEmpty);
    }
    final visto = latin1.decode(aire.escuchado);
    expect(visto, isNot(contains('CONFIDENCIAL')));
    // Tampoco se ven las claves públicas: un espía no sabe quién habla con quién.
    expect(visto, isNot(contains(latin1.decode(ana.yo!.dh.publica))));
    expect(visto, isNot(contains(latin1.decode(dani.yo!.dh.publica))));
  });

  test('mula digital: Beto lleva el mensaje caminando y vuelve con la confirmación', () async {
    presentar(ana, caro);
    var cable = acercar(ana, beto);
    final m = ana.enviarTexto(chat(caro), 'Estamos en el refugio');
    await hasta(() => estado(ana, m) == EstadoMensaje.enRed, nodos: [ana, beto], motivo: 'carga');
    await cable.cerrar();
    await hasta(() => beto.red.vecinos.isEmpty, motivo: 'separación');

    reloj.pasar(const Duration(hours: 5));
    cable = acercar(beto, caro);
    await hasta(() => textos(caro, ana).isNotEmpty, nodos: [beto, caro], motivo: 'entrega por mula');
    expect(textos(caro, ana), ['Estamos en el refugio']);
    // Beto ya entregó: borra la copia ajena y conserva solo el acuse.
    await reposar([beto, caro]);
    final ids = [for (final g in beto.almacen.buzon()) g.id];
    final enviado = ana.almacen.bd.select('SELECT paquete FROM envios WHERE mensaje = ?', [m.id]).single['paquete'];
    expect(ids, isNot(contains(enviado)));
    await cable.cerrar();

    reloj.pasar(const Duration(hours: 3));
    acercar(beto, ana);
    await hasta(() => estado(ana, m) == EstadoMensaje.entregado, nodos: [ana, beto], motivo: 'acuse de vuelta');
  });

  test('un mensaje vencido ya no se entrega', () async {
    presentar(ana, beto);
    ana.enviarTexto(chat(beto), 'viejo');
    reloj.pasar(const Duration(days: 8));
    acercar(ana, beto);
    await reposar([ana, beto]);
    expect(textos(beto, ana), isEmpty);
  });

  test('tras revocar, los mensajes de esa persona no entran', () async {
    presentar(ana, beto);
    acercar(ana, beto);
    final m = ana.enviarTexto(chat(beto), 'uno');
    await hasta(() => estado(ana, m) == EstadoMensaje.entregado, nodos: [ana, beto]);
    beto.revocar(beto.contactos[ana.miId]!);
    await reposar([ana, beto]);
    ana.enviarTexto(chat(beto), 'dos');
    await reposar([ana, beto]);
    expect(textos(beto, ana), ['uno']);
    expect(() => beto.enviarTexto(chat(ana), 'x'), throwsA(isA<Aviso>()));
    // Y si la perdona, la conversación vuelve a funcionar.
    beto.agregarContacto(ana.miTarjeta, enPersona: false);
    final v = beto.enviarTexto(chat(ana), 'volvamos');
    await hasta(() => estado(beto, v) == EstadoMensaje.entregado, nodos: [ana, beto], motivo: 'reconciliación');
  });

  test('un atacante que cambia los datos en el aire solo consigue cortar la conexión', () async {
    presentar(ana, beto);
    final cable = acercar(ana, beto);
    await hasta(() => ana.red.vecinos.isNotEmpty && beto.red.vecinos.isNotEmpty);
    cable.alterar = (d) => Uint8List.fromList(d)..[d.length - 1] ^= 1;
    final m = ana.enviarTexto(chat(beto), 'intacto');
    await hasta(() => beto.red.vecinos.isEmpty, nodos: [ana, beto], motivo: 'corte');
    expect(textos(beto, ana), isEmpty);
    acercar(ana, beto);
    await hasta(() => estado(ana, m) == EstadoMensaje.entregado, nodos: [ana, beto], motivo: 'reintento');
    expect(textos(beto, ana), ['intacto']);
  });

  test('dos medios a la vez: no se duplica y cambia solo si uno se cae', () async {
    presentar(ana, beto);
    acercar(ana, beto);
    final wifi = acercar(ana, beto, Medio.wifi);
    await hasta(() => ana.red.vecinos.values.firstOrNull?.medios.length == 2, motivo: 'dos medios');
    final m = ana.enviarTexto(chat(beto), 'uno');
    await hasta(() => estado(ana, m) == EstadoMensaje.entregado, nodos: [ana, beto]);
    await wifi.cerrar();
    final n = ana.enviarTexto(chat(beto), 'dos');
    await hasta(() => estado(ana, n) == EstadoMensaje.entregado, nodos: [ana, beto]);
    expect(textos(beto, ana), ['dos', 'uno']);
  });

  test('grupo privado: todos reciben, incluso quienes no se conocían', () async {
    presentar(ana, beto);
    presentar(ana, caro);
    acercar(ana, beto);
    acercar(beto, caro);
    final g = ana.crearGrupo('Rescate', [beto.miId, caro.miId]);
    final todos = [ana, beto, caro];
    await hasta(() => beto.grupo(g.id) != null && caro.grupo(g.id) != null, nodos: todos, motivo: 'grupo');
    final m = beto.enviarTexto(g.chat, 'Vamos al puente');
    await hasta(() => estado(beto, m) == EstadoMensaje.entregado, nodos: todos, motivo: 'mensaje de grupo');
    expect(ana.mensajes(g.chat).single.texto, 'Vamos al puente');
    expect(caro.mensajes(g.chat).single.autor, beto.miId);
    expect(caro.contactos[beto.miId]!.estado, EstadoContacto.soloGrupo);
    // Quien sale del grupo deja de verlo.
    ana.cambiarMiembros(ana.grupo(g.id)!, [beto.miId]);
    await hasta(() => caro.grupo(g.id) == null, nodos: todos, motivo: 'salida');
    expect(beto.grupo(g.id)!.miembros, hasLength(2));
  });

  test('canal público: solo lo lee quien sabe la contraseña', () async {
    final a = await ana.unirseACanal('#Barrio', contrasena: 'clave');
    final c = await caro.unirseACanal('barrio', contrasena: 'clave');
    final d = await dani.unirseACanal('barrio', contrasena: 'otra');
    expect(a.id, c.id);
    acercar(ana, beto);
    acercar(beto, caro);
    acercar(caro, dani);
    final todos = [ana, beto, caro, dani];
    ana.enviarTexto(a.chat, 'Hay agua en la escuela');
    await hasta(() => caro.mensajes(c.chat).isNotEmpty, nodos: todos, motivo: 'canal');
    await reposar(todos);
    expect(caro.nombreDe(caro.mensajes(c.chat).single.autor), startsWith('Ana'));
    expect(dani.mensajes(d.chat), isEmpty);
  });

  test('archivo de 100 KB: llega entero en trozos', () async {
    presentar(ana, beto);
    acercar(ana, beto, Medio.wifi);
    final datos = Sodio.i.aleatorio(100 * 1024);
    final m = ana.enviarArchivo(chat(beto), 'plano.pdf', datos);
    await hasta(() => estado(ana, m) == EstadoMensaje.entregado, nodos: [ana, beto], motivo: 'archivo');
    final r = beto.mensajes(chat(ana)).single;
    expect([r.tipo, r.texto], [Tipo.archivo, 'plano.pdf']);
    expect(r.datos, datos);
    expect(() => ana.enviarArchivo(chat(beto), 'x', Uint8List(Nodo.maxArchivo + 1)), throwsA(isA<Aviso>()));
  });

  test('SOS: llega con ubicación y se actualiza sin llenar el chat', () async {
    presentar(ana, beto);
    acercar(ana, beto);
    ana.ubicar = () async => const Ubicacion(12.13282, -86.2504, precision: 8);
    await ana.iniciarSos('El puente cayó', canalAbierto: true);
    await hasta(() => textos(beto, ana).isNotEmpty, nodos: [ana, beto], motivo: 'sos');
    final r = beto.mensajes(chat(ana)).single;
    expect([r.tipo, r.texto, r.prioridad], [Tipo.sos, 'El puente cayó', Prioridad.critica]);
    expect(r.ubicacion!.latitud, closeTo(12.13282, .00001));
    expect(beto.contactos[ana.miId]!.lugar!.nota, 1);

    reloj.pasar(const Duration(minutes: 3));
    ana.ubicar = () async => const Ubicacion(12.2, -86.2504, precision: 8);
    await hasta(() => beto.mensajes(chat(ana)).single.ubicacion!.latitud > 12.19, nodos: [ana, beto], motivo: 'nuevo');
    reloj.pasar(const Duration(minutes: 1));
    await ana.terminarSos();
    await hasta(() => beto.mensajes(chat(ana)).single.tipo == Tipo.aSalvo, nodos: [ana, beto], motivo: 'a salvo');
    expect(ana.sosActivo, isFalse);
    // El canal abierto también lo recibió.
    expect(beto.mensajes(beto.canales.first.chat), isNotEmpty);
  });

  test('los mensajes con duración se borran después de leerlos', () async {
    presentar(ana, beto);
    acercar(ana, beto);
    ana.enviarTexto(chat(beto), 'fugaz', duracion: const Duration(minutes: 5));
    await hasta(() => textos(beto, ana).isNotEmpty, nodos: [ana, beto]);
    beto.marcarLeido(chat(ana));
    reloj.pasar(const Duration(minutes: 6));
    await hasta(() => textos(beto, ana).isEmpty && textos(ana, beto).isEmpty, nodos: [ana, beto], motivo: 'borrado');
  });

  test('sin historial de rutas no se guarda por dónde llegó', () async {
    presentar(ana, beto);
    beto.ponerOpcion('rutas', false);
    acercar(ana, beto);
    ana.enviarTexto(chat(beto), 'x');
    await hasta(() => textos(beto, ana).isNotEmpty, nodos: [ana, beto]);
    final r = beto.mensajes(chat(ana)).single;
    expect([r.medio, r.saltos], [null, 0]);
  });

  test('quien no quiere retransmitir no carga mensajes ajenos', () async {
    presentar(ana, caro);
    beto.ponerOpcion('retransmitir', false);
    acercar(ana, beto);
    ana.enviarTexto(chat(caro), 'x');
    await reposar([ana, beto]);
    expect(beto.almacen.resumenBuzon().ajenos, 0);
  });

  test('personas cerca: solo aparece quien lo eligió', () async {
    acercar(ana, beto);
    beto.ponerOpcion('visible', true);
    await hasta(() => ana.cercanos.isNotEmpty, nodos: [ana, beto], motivo: 'cercanos');
    expect(ana.cercanos.single.alias, 'Beto');
    expect(beto.cercanos, isEmpty);
  });
}
