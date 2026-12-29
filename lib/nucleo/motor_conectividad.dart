/// El "cerebro" que elige por dónde mandar cada mensaje, para que la persona solo pulse Enviar.
library;

import 'contenido.dart';
import 'enlace.dart';
import 'transporte.dart';

/// Nota de 0 a 1 para un medio: rapidez, confianza y gasto de batería.
double puntuar(
  Medio medio, {
  required int tamano,
  required double fiabilidad,
  required double demora,
  required double bateria,
}) {
  final segundos = demora + tamano / medio.velocidad;
  final rapidez = 1 / (1 + segundos);
  // Con poca batería el gasto pesa el doble.
  final gasto = (medio.energia * (bateria < .2 ? 2 : 1)).clamp(0, 1);
  return .45 * rapidez + .4 * fiabilidad + .15 * (1 - gasto);
}

/// Devuelve los enlaces por los que conviene mandar. Lo normal es uno; en una emergencia, todos a la vez.
List<Enlace> elegirEnlaces(
  Iterable<Enlace> enlaces, {
  required int tamano,
  required Prioridad prioridad,
  required double bateria,
}) {
  final abiertos = enlaces.where((e) => e.abierto).toList();
  if (prioridad == Prioridad.critica || abiertos.length < 2) return abiertos;
  double nota(Enlace e) =>
      puntuar(e.canal.medio, tamano: tamano, fiabilidad: e.fiabilidad, demora: e.demora, bateria: bateria);
  abiertos.sort((a, b) => nota(b).compareTo(nota(a)));
  return [abiertos.first];
}

/// Decide si un paquete merece gastar tiempo de radio, que es escaso y lento.
bool convieneRadio({
  required int tamano,
  required int maximo,
  required Prioridad prioridad,
  required bool hayRutaDirecta,
  required double bateria,
}) {
  if (tamano > maximo) return false;
  if (prioridad == Prioridad.critica) return true;
  if (hayRutaDirecta) return false;
  return bateria > .15 || prioridad == Prioridad.alta;
}
