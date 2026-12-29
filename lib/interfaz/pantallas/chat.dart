/// Una conversación. El borde de cada mensaje tiene el color del medio por el que llegó.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../nucleo/contenido.dart';
import '../../nucleo/modelos.dart';
import '../../nucleo/nodo.dart';
import '../../plataforma/puente.dart';
import '../central.dart';
import '../tema.dart';
import 'contactos.dart';
import 'inicio.dart';
import 'mapa.dart';

class PantallaChat extends StatefulWidget {
  const PantallaChat(this.chat, {super.key});
  final String chat;

  @override
  State<PantallaChat> createState() => _PantallaChatState();
}

class _PantallaChatState extends State<PantallaChat> {
  final _texto = TextEditingController();
  Prioridad _prioridad = Prioridad.normal;
  Duration _duracion = Duration.zero;
  DateTime? _grabando;
  late Central _c;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c = Central.de(context)..chatAbierto = widget.chat;
    // Se marca como leído después de dibujar, para no cambiar datos a mitad del dibujo.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _c.enPantalla) _c.nodo.marcarLeido(widget.chat);
    });
  }

  @override
  void dispose() {
    _c.chatAbierto = null;
    _texto.dispose();
    super.dispose();
  }

  Future<void> _enviar() => intentar(context, () async {
    _c.nodo.enviarTexto(widget.chat, _texto.text, prioridad: _prioridad, duracion: _duracion);
    _texto.clear();
    setState(() => _prioridad = Prioridad.normal);
  });

  Future<void> _voz() => intentar(context, () async {
    final desde = _grabando;
    if (desde == null) {
      if (!await Puente.permiso('voz')) throw const Aviso('Activa el permiso del micrófono para grabar.');
      await Puente.pedir<void>('voz.grabar');
      setState(() => _grabando = DateTime.now());
      return;
    }
    final datos = await Puente.pedir<Uint8List>('voz.parar');
    setState(() => _grabando = null);
    final s = DateTime.now().difference(desde).inSeconds;
    if (datos != null && s > 0) {
      _c.nodo.enviarArchivo(widget.chat, 'voz.amr', datos, voz: true, segundosVoz: s.clamp(1, 60));
    }
  });

  /// El canal de emergencias no se abandona: se silencia en Ajustes.
  Future<void> _salirDelCanal() async {
    final canal = _c.nodo.canales.firstWhere((k) => k.chat == widget.chat);
    if (canal.nombre == Nodo.nombreCanalSos) return avisar(context, 'Puedes silenciarlo en Ajustes.');
    if (!await confirmar(context, 'Salir de #${canal.nombre}', 'Se borrarán sus mensajes de este teléfono.', 'Salir')) {
      return;
    }
    if (mounted) Navigator.pop(context);
    _c.nodo.salirDeCanal(canal);
  }

  void _opciones() {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        builder: (hoja) {
          Widget opcion(IconData i, String t, String s, Future<void> Function() f) => ListTile(
            leading: Icon(i),
            title: Text(t),
            subtitle: Text(s, style: letra(13, color: Tono.tenue)),
            onTap: () {
              Navigator.pop(hoja);
              unawaited(intentar(context, f));
            },
          );
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                opcion(Icons.place_outlined, 'Mi ubicación', 'Ocupa 8 bytes: cabe hasta por radio', () async {
                  _c.nodo.enviarUbicacion(widget.chat, await _c.miUbicacion());
                }),
                _c.nodo.enVivo.containsKey(widget.chat)
                    ? opcion(
                        Icons.location_disabled,
                        'Dejar de compartir en vivo',
                        'Tu ubicación ya no se actualizará',
                        () async => _c.nodo.dejarDeCompartir(widget.chat),
                      )
                    : opcion(
                        Icons.share_location,
                        'Ubicación en vivo',
                        'Se actualiza cada minuto durante 1 hora',
                        () async {
                          await _c.miUbicacion();
                          _c.nodo.compartirEnVivo(widget.chat, const Duration(hours: 1));
                          await _c.encender();
                        },
                      ),
                if (!widget.chat.startsWith('k:'))
                  opcion(
                    Icons.attach_file,
                    'Archivo o foto',
                    'Hasta 512 KB. A las fotos se les quitan los datos ocultos',
                    () async {
                      final m = await Puente.pedir<Evento>('archivo.elegir');
                      if (m != null) {
                        _c.nodo.enviarArchivo(widget.chat, m['nombre']! as String, m['datos']! as Uint8List);
                      }
                    },
                  ),
                opcion(
                  Icons.priority_high,
                  _prioridad == Prioridad.alta ? 'Quitar prioridad' : 'Mensaje prioritario',
                  'Viaja con más copias y pasa primero',
                  () async =>
                      setState(() => _prioridad = _prioridad == Prioridad.alta ? Prioridad.normal : Prioridad.alta),
                ),
                opcion(Icons.timer_outlined, 'Mensajes que se borran', _nombreDuracion(_duracion), () async {
                  final d = await showDialog<Duration>(
                    context: context,
                    builder: (c) => SimpleDialog(
                      title: const Text('Borrar después de leerse'),
                      children: [
                        for (final d in const [
                          Duration.zero,
                          Duration(minutes: 5),
                          Duration(hours: 1),
                          Duration(days: 1),
                        ])
                          SimpleDialogOption(onPressed: () => Navigator.pop(c, d), child: Text(_nombreDuracion(d))),
                      ],
                    ),
                  );
                  if (d != null) setState(() => _duracion = d);
                }),
              ],
            ),
          );
        },
      ),
    );
  }

  static String _nombreDuracion(Duration d) => switch (d.inMinutes) {
    0 => 'No se borran',
    5 => 'A los 5 minutos',
    60 => 'A la hora',
    _ => 'Al día siguiente',
  };

  @override
  Widget build(BuildContext context) {
    final nodo = _c.nodo;
    final mensajes = nodo.mensajes(widget.chat);
    final contacto = widget.chat.startsWith('c:') ? nodo.contactos[widget.chat.substring(2)] : null;
    final solicitud = contacto?.estado == EstadoContacto.solicitud;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () => switch (widget.chat[0]) {
            'c' when contacto != null => ir(context, DetalleContacto(contacto.id)),
            'g' => ir(context, DetalleGrupo(widget.chat.substring(2))),
            'k' => unawaited(_salirDelCanal()),
            _ => null,
          },
          child: Row(
            children: [
              Avatar(widget.chat, lado: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(nodo.tituloDe(widget.chat), overflow: TextOverflow.ellipsis),
                    Text(_subtitulo(nodo, contacto), style: letra(13, color: Tono.tenue)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: mensajes.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(40),
                      child: Text(
                        widget.chat.startsWith('k:') ? 'Canal público: lo lee cualquiera que conozca su nombre.' : 'Escribe el primer mensaje. Si no hay nadie cerca, esperará en tu teléfono y saldrá solo.',
                        textAlign: TextAlign.center,
                        style: letra(16, color: Tono.tenue),
                      ),
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    itemCount: mensajes.length,
                    itemBuilder: (_, i) => _Globo(mensajes[i], mostrarAutor: !widget.chat.startsWith('c:')),
                  ),
          ),
          if (solicitud) _Solicitud(contacto!) else _barra(),
        ],
      ),
    );
  }

  String _subtitulo(Nodo nodo, Contacto? c) {
    if (widget.chat.startsWith('k:')) return 'Canal público';
    if (widget.chat.startsWith('g:')) return '${nodo.grupo(widget.chat.substring(2))?.miembros.length ?? 0} personas';
    if (c == null) return '';
    return c.verificado ? 'Identidad verificada' : 'Sin verificar: toca para comprobar quién es';
  }

  Widget _barra() => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_prioridad == Prioridad.alta || _duracion > Duration.zero)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                [
                  if (_prioridad == Prioridad.alta) 'Prioritario',
                  if (_duracion > Duration.zero) 'Se borra ${_nombreDuracion(_duracion).toLowerCase()}',
                ].join(' · '),
                style: letra(13, peso: 600, color: Tono.radio),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'Adjuntar y opciones',
                onPressed: _opciones,
                icon: const Icon(Icons.add_circle_outline),
              ),
              Expanded(
                child: _grabando != null
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                        child: Text('Grabando… toca el botón para enviar', style: letra(16, color: Tono.alerta)),
                      )
                    : TextField(
                        key: const Key('texto'),
                        controller: _texto,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: 2000,
                        textCapitalization: TextCapitalization.sentences,
                        // El teclado no aprende ni sugiere a partir de lo que escribes aquí.
                        enableIMEPersonalizedLearning: false,
                        decoration: const InputDecoration(hintText: 'Mensaje', counterText: '', isDense: true),
                      ),
              ),
              const SizedBox(width: 6),
              ValueListenableBuilder(
                valueListenable: _texto,
                builder: (_, t, _) => t.text.trim().isEmpty && !widget.chat.startsWith('k:')
                    ? IconButton.filled(
                        tooltip: _grabando == null ? 'Grabar nota de voz' : 'Enviar nota de voz',
                        onPressed: _voz,
                        icon: Icon(_grabando == null ? Icons.mic_none : Icons.arrow_upward),
                      )
                    : IconButton.filled(
                        key: const Key('enviar'),
                        tooltip: 'Enviar',
                        onPressed: _enviar,
                        icon: const Icon(Icons.arrow_upward),
                      ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Aviso cuando escribe alguien que no está entre mis contactos.
class _Solicitud extends StatelessWidget {
  const _Solicitud(this.contacto);
  final Contacto contacto;

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo;
    return Container(
      color: Tono.panel,
      padding: const EdgeInsets.all(16),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${contacto.nombre} quiere hablar contigo. Acepta solo si sabes quién es: todavía no está verificado.',
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(onPressed: () => nodo.revocar(contacto), child: const Text('Rechazar')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const Key('aceptar'),
                    onPressed: () => nodo.agregarContacto(contacto.tarjeta, enPersona: false),
                    child: const Text('Aceptar'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Globo extends StatelessWidget {
  const _Globo(this.m, {required this.mostrarAutor});
  final Mensaje m;
  final bool mostrarAutor;

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo;
    final critico = m.tipo == Tipo.sos;
    final color = critico ? Tono.alerta : (Tono.deNombre(m.medio) ?? Tono.linea);
    return Align(
      alignment: m.mio ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .8),
        child: GestureDetector(
          onLongPress: () async {
            if (await confirmar(
              context,
              'Borrar mensaje',
              'Se borrará de este teléfono. Si aún no salió, no se enviará.',
              'Borrar',
              peligro: true,
            )) {
              nodo.borrarMensaje(m);
            }
          },
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: m.mio ? Tono.relieve : Tono.panel,
              borderRadius: BorderRadius.circular(16),
            ),
            child: IntrinsicWidth(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: m.mio ? null : Border(left: BorderSide(color: color, width: 4)),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 9, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (mostrarAutor && !m.mio)
                        Text(nodo.nombreDe(m.autor), style: letra(13, peso: 650, color: Tono.bluetooth)),
                      if (m.prioridad == Prioridad.alta)
                        Text('Prioritario', style: letra(13, peso: 650, color: Tono.radio)),
                      _cuerpo(context),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!m.mio && m.saltos > 0) ...[
                            Recorrido(saltos: m.saltos, color: color),
                            const SizedBox(width: 8),
                          ],
                          if (m.duracion > 0) ...[
                            const Icon(Icons.timer_outlined, size: 13, color: Tono.tenue),
                            const SizedBox(width: 4),
                          ],
                          Text(hora(m.creado), style: letra(12, color: Tono.tenue)),
                          if (m.mio) ...[const SizedBox(width: 6), _Estado(m.estado)],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cuerpo(BuildContext context) {
    final u = m.ubicacion;
    if (u != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m.tipo != Tipo.ubicacion) Text(m.texto, style: letra(17, peso: 650)),
          if (u.valida) ...[
            Text('$u', style: letra(15, mono: true)),
            Text(
              'Batería ${(u.bateria * 100).round()} % · error de ${u.precision.round()} m',
              style: letra(13, color: Tono.tenue),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => ir(
                context,
                Scaffold(
                  appBar: AppBar(title: const Text('Ubicación')),
                  body: PantallaMapa(centro: u),
                ),
              ),
              icon: const Icon(Icons.map_outlined, size: 18),
              label: const Text('Ver en el mapa'),
            ),
          ] else
            Text('Sin posición GPS', style: letra(14, color: Tono.tenue)),
        ],
      );
    }
    if (m.tipo == Tipo.voz || m.tipo == Tipo.archivo) {
      final voz = m.tipo == Tipo.voz, listo = m.datos != null;
      return InkWell(
        onTap: !listo
            ? null
            : () => unawaited(
                intentar(context, () async {
                  if (voz) {
                    await Puente.pedir<void>('voz.reproducir', {'datos': m.datos});
                  } else if (await Puente.pedir<bool>('archivo.guardar', {'nombre': m.texto, 'datos': m.datos}) ==
                          true &&
                      context.mounted) {
                    avisar(context, 'Archivo guardado');
                  }
                }),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (listo && !voz && m.texto.toLowerCase().endsWith('.jpg'))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(m.datos!, cacheWidth: 800, errorBuilder: (_, _, _) => const SizedBox()),
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(voz ? Icons.play_circle_outline : Icons.insert_drive_file_outlined),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    voz ? 'Nota de voz · ${m.texto} s' : m.texto + (listo ? '' : ' · llegando…'),
                    style: letra(16),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return SelectableText(m.texto, style: letra(16));
  }
}

/// Estado de un mensaje propio, con palabras para quien no reconoce los iconos.
class _Estado extends StatelessWidget {
  const _Estado(this.e);
  final EstadoMensaje e;

  @override
  Widget build(BuildContext context) {
    final (icono, texto, color) = switch (e) {
      EstadoMensaje.pendiente => (Icons.schedule, 'Esperando', Tono.tenue),
      EstadoMensaje.enRed => (Icons.near_me_outlined, 'En camino', Tono.bluetooth),
      EstadoMensaje.entregado => (Icons.done_all, 'Entregado', Tono.wifi),
      EstadoMensaje.recibido => (Icons.done, '', Tono.tenue),
      EstadoMensaje.fallido => (Icons.error_outline, 'No llegó', Tono.alerta),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icono, size: 14, color: color),
        const SizedBox(width: 3),
        Text(texto, style: letra(12, peso: 600, color: color)),
      ],
    );
  }
}
