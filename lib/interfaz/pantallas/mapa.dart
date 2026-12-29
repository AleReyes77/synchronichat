/// Mapa sin Internet. Trae los contornos de los países y acepta mapas detallados en formato MBTiles.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../nucleo/bytes.dart';
import '../../nucleo/compresion.dart';
import '../../nucleo/nodo.dart';
import '../../plataforma/puente.dart';
import '../central.dart';
import '../tema.dart';

/// Lee cuadros de mapa guardados en un archivo MBTiles (una base SQLite con imágenes).
class CuadrosLocales extends TileProvider {
  CuadrosLocales(String ruta) : _bd = sql.sqlite3.open(ruta, mode: sql.OpenMode.readOnly);
  final sql.Database _bd;

  static final Uint8List _vacio = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  );

  int? get zoomMaximo {
    final r = _bd.select('SELECT MAX(zoom_level) AS z FROM tiles');
    return r.first['z'] as int?;
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    // MBTiles cuenta las filas de abajo hacia arriba.
    final TileCoordinates(:x, :y, :z) = coordinates;
    final fila = (1 << z) - 1 - y;
    final r = _bd.select('SELECT tile_data FROM tiles WHERE zoom_level = ? AND tile_column = ? AND tile_row = ?', [
      z,
      x,
      fila,
    ]);
    return MemoryImage(r.isEmpty ? _vacio : r.first['tile_data'] as Uint8List);
  }

  @override
  void dispose() {
    _bd.close();
    super.dispose();
  }
}

class PantallaMapa extends StatefulWidget {
  const PantallaMapa({this.centro, super.key});
  final Ubicacion? centro;

  @override
  State<PantallaMapa> createState() => _PantallaMapaState();
}

class _PantallaMapaState extends State<PantallaMapa> {
  static List<Polygon<Object>>? _paises;
  final _control = MapController();
  CuadrosLocales? _cuadros;
  Ubicacion? _yo;

  @override
  void initState() {
    super.initState();
    unawaited(_cargar());
  }

  Future<void> _cargar() async {
    if (_paises == null) {
      final lista = jsonDecode(await rootBundle.loadString('assets/mapa/paises.json')) as List<Object?>;
      _paises = [
        for (final p in lista.cast<List<Object?>>())
          for (final anillo in (p[1]! as List<Object?>).cast<List<Object?>>())
            Polygon(
              points: [
                for (var i = 0; i + 1 < anillo.length; i += 2)
                  LatLng((anillo[i]! as num).toDouble(), (anillo[i + 1]! as num).toDouble()),
              ],
              color: Tono.relieve,
              borderColor: Tono.linea,
              borderStrokeWidth: 1,
            ),
      ];
    }
    final carpeta = await Puente.pedir<String>('carpeta');
    final guardado = File('$carpeta/mapa.mbtiles');
    if (carpeta != null && guardado.existsSync()) {
      try {
        _abrirCuadros(guardado.path);
      } on Aviso {
        // Un mapa que no sirve se quita, para no fallar cada vez que se abre esta pantalla.
        guardado.deleteSync();
      }
    }
    if (mounted) setState(() {});
  }

  void _abrirCuadros(String ruta) {
    try {
      final n = CuadrosLocales(ruta);
      if (n.zoomMaximo == null) throw const Aviso('El archivo no contiene mapas.');
      _cuadros = n;
    } on sql.SqliteException {
      throw const Aviso('Ese archivo no es un mapa MBTiles con imágenes.');
    }
  }

  @override
  void dispose() {
    _control.dispose();
    super.dispose();
  }

  Future<void> _buscarme() => intentar(context, () async {
    final u = await Central.de(context).miUbicacion();
    setState(() => _yo = u);
    _control.move(LatLng(u.latitud, u.longitud), 14);
  });

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo;
    final gente = nodo.contactos.values.where((c) => c.lugar != null).toList();
    final centro = widget.centro ?? _yo ?? gente.firstOrNull?.lugar;
    return Stack(
      children: [
        FlutterMap(
          mapController: _control,
          options: MapOptions(
            // Sin ninguna ubicación conocida, muestra Centroamérica.
            initialCenter: centro == null ? const LatLng(13, -85) : LatLng(centro.latitud, centro.longitud),
            initialZoom: centro == null ? 5 : 12,
            minZoom: 2,
            maxZoom: 18,
            backgroundColor: const Color(0xFF0B151B),
          ),
          children: [
            PolygonLayer<Object>(polygons: _paises ?? const <Polygon<Object>>[]),
            if (_cuadros != null) TileLayer(tileProvider: _cuadros, maxNativeZoom: _cuadros!.zoomMaximo ?? 14),
            MarkerLayer(
              markers: [
                for (final c in gente)
                  _marca(c.lugar!, c.nombre, c.lugar!.nota == 1 ? Tono.alerta : Tono.bluetooth, _hace(c.lugarEn)),
                if (_yo != null) _marca(_yo!, 'Tú', Tono.wifi, null),
                if (widget.centro != null) _marca(widget.centro!, 'Aquí', Tono.radio, null),
              ],
            ),
            Scalebar(
              textStyle: letra(13, color: Tono.claro),
              lineColor: Tono.claro,
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: Column(
            children: [
              FloatingActionButton.small(
                heroTag: 'mapa',
                tooltip: 'Agregar un mapa detallado',
                backgroundColor: Tono.relieve,
                foregroundColor: Tono.claro,
                onPressed: () => intentar(context, () async {
                  if (!await confirmar(
                    context,
                    'Agregar mapa detallado',
                    'Elige un archivo .mbtiles con imágenes de tu zona, descargado antes de quedarte sin Internet.',
                    'Elegir archivo',
                  )) {
                    return;
                  }
                  final ruta = await Puente.pedir<String>('archivo.mapa');
                  if (ruta != null) setState(() => _abrirCuadros(ruta));
                }),
                child: const Icon(Icons.layers_outlined),
              ),
              const SizedBox(height: 10),
              FloatingActionButton(
                heroTag: 'yo',
                tooltip: 'Dónde estoy',
                onPressed: _buscarme,
                child: const Icon(Icons.my_location),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _hace(int cuando) {
    final m = (segundos(DateTime.now()) - cuando) ~/ 60;
    return m < 1 ? 'ahora' : (m < 60 ? 'hace $m min' : (m < 1440 ? 'hace ${m ~/ 60} h' : 'hace ${m ~/ 1440} días'));
  }

  static Marker _marca(Ubicacion u, String nombre, Color color, String? nota) => Marker(
    point: LatLng(u.latitud, u.longitud),
    width: 130,
    height: 62,
    alignment: Alignment.topCenter,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: Tono.noche, borderRadius: BorderRadius.circular(8)),
          child: Text(
            nota == null ? nombre : '$nombre · $nota',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: letra(13, peso: 600, color: Tono.claro),
          ),
        ),
        Icon(Icons.place, color: color, size: 32),
      ],
    ),
  );
}
