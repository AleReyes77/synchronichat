// Un nodo de Synchronichat en la computadora, para probar la app con un solo teléfono.
// Conecta la laptop y el teléfono a la misma red Wi-Fi (no hace falta Internet) y ejecuta:
//   dart run herramientas/nodo_pc.dart
// Con --eco responde solo a cada mensaje. Con --puerto=47474 fija el puerto.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:synchronichat/nucleo/almacen.dart';
import 'package:synchronichat/nucleo/identidad.dart';
import 'package:synchronichat/nucleo/modelos.dart';
import 'package:synchronichat/nucleo/nodo.dart';
import 'package:synchronichat/nucleo/transporte.dart';
import 'package:synchronichat/nucleo/transportes/red_local.dart';

Future<void> main(List<String> args) async {
  final eco = args.contains('--eco');
  final fijo = args.where((a) => a.startsWith('--puerto=')).map((a) => int.parse(a.substring(9))).firstOrNull;
  // La identidad del nodo de prueba vive solo en memoria: al cerrar, desaparece.
  final nodo = Nodo(Almacen.enMemoria())
    ..crearIdentidad('Laptop')
    ..ponerOpcion('visible', true);
  final red = RedLocal(nodo.red.idTemporal, puertoFijo: fijo ?? 0, yaConectado: nodo.conectadoPorWifi);
  red.canales.listen(nodo.red.agregarCanal);
  await red.iniciar(ModoEnergia.normal);
  Timer.periodic(const Duration(seconds: 3), (_) => unawaited(nodo.tic()));

  stdout
    ..writeln('Nodo de prueba encendido en ${(await red.misDirecciones()).join('  ')}')
    ..writeln('Mis 4 palabras: ${(await Nodo.palabrasDe(nodo.miTarjeta)).join(' ')}')
    ..writeln('Mi tarjeta: ${nodo.miTarjeta.qr}')
    ..writeln('Escribe un texto y Enter para mandarlo a todos tus contactos. Pega una tarjeta para agregar a alguien.');

  nodo.alLlegar = (m, titulo) {
    stdout.writeln('[$titulo] ${m.texto}  (${m.medio}, ${m.saltos} saltos)');
    if (eco && !m.chat.startsWith('k:')) nodo.enviarTexto(m.chat, 'Recibido: ${m.texto}');
  };
  // En la computadora de pruebas se acepta a todo el que llegue. La app siempre pregunta.
  nodo.cambios.listen((_) {
    for (final c in nodo.contactos.values.where((c) => c.estado == EstadoContacto.solicitud).toList()) {
      nodo.agregarContacto(c.tarjeta, enPersona: false);
      stdout.writeln('Contacto aceptado: ${c.nombre}');
    }
  });
  stdin.transform(utf8.decoder).transform(const LineSplitter()).listen((linea) {
    try {
      if (linea.startsWith(Tarjeta.prefijoQr)) {
        stdout.writeln('Agregado: ${nodo.agregarContacto(Tarjeta.deQr(linea), enPersona: true).nombre}');
      } else if (linea.trim().isNotEmpty) {
        for (final c in nodo.contactos.values.where((c) => c.estado == EstadoContacto.aceptado)) {
          nodo.enviarTexto(c.chat, linea);
        }
      }
    } on Exception catch (e) {
      stdout.writeln('$e');
    }
  });
}
