/// Pantalla principal con cuatro pestañas: Chats, Red, Mapa y SOS.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../nucleo/contenido.dart';
import '../../nucleo/modelos.dart';
import '../../nucleo/transporte.dart';
import '../central.dart';
import '../tema.dart';
import 'ajustes.dart';
import 'chat.dart';
import 'contactos.dart';
import 'mapa.dart';
import 'red.dart';
import 'sos.dart';

class Inicio extends StatefulWidget {
  const Inicio({super.key});

  @override
  State<Inicio> createState() => _InicioState();
}

class _InicioState extends State<Inicio> {
  int _pestana = 0;

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(const ['Synchronichat', 'Red', 'Mapa', 'Emergencia'][_pestana]),
        actions: [
          IconButton(
            tooltip: 'Mi código',
            icon: const Icon(Icons.qr_code_2),
            onPressed: () => ir(context, const MiCodigo()),
          ),
          IconButton(tooltip: 'Ajustes', icon: const Icon(Icons.tune), onPressed: () => ir(context, const Ajustes())),
        ],
      ),
      body: switch (_pestana) {
        0 => const _Chats(),
        1 => const PantallaRed(),
        2 => const PantallaMapa(),
        _ => const PantallaSos(),
      },
      floatingActionButton: _pestana != 0
          ? null
          : FloatingActionButton.extended(
              key: const Key('nuevo'),
              onPressed: () => ir(context, const NuevaConversacion()),
              icon: const Icon(Icons.add),
              label: Text('Nuevo', style: letra(16, peso: 650, color: Tono.noche)),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _pestana,
        onDestinationSelected: (i) => setState(() => _pestana = i),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chats'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: c.nodo.red.vecinos.isNotEmpty,
              backgroundColor: Tono.wifi,
              textColor: Tono.noche,
              label: Text('${c.nodo.red.vecinos.length}'),
              child: const Icon(Icons.hub_outlined),
            ),
            label: 'Red',
          ),
          const NavigationDestination(icon: Icon(Icons.map_outlined), label: 'Mapa'),
          NavigationDestination(
            icon: Icon(Icons.sos, color: c.nodo.sosActivo ? Tono.alerta : null),
            label: 'SOS',
          ),
        ],
      ),
    );
  }
}

void ir(BuildContext c, Widget pantalla) =>
    unawaited(Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => pantalla)));

/// Una línea que dice, sin tecnicismos, si hay alguien al alcance.
class EstadoRed extends StatelessWidget {
  const EstadoRed({super.key});

  @override
  Widget build(BuildContext context) {
    final red = Central.de(context).nodo.red;
    final n = red.vecinos.length;
    final medios = {for (final v in red.vecinos.values) ...v.medios, if (red.radio?.activo ?? false) Medio.radio};
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: Tono.panel, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          for (final m in <Medio?>[if (medios.isEmpty) null, ...medios])
            Container(
              width: 9,
              height: 9,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(shape: BoxShape.circle, color: m == null ? Tono.linea : Tono.de(m)),
            ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              medios.isEmpty
                  ? 'Nadie cerca por ahora. Tus mensajes esperan y salen solos.'
                  : '${n == 0
                            ? 'Radio encendida'
                            : n == 1
                            ? '1 teléfono cerca'
                            : '$n teléfonos cerca'} · '
                        '${medios.map((m) => m.nombre).join(', ')}',
              style: letra(14, color: Tono.tenue),
            ),
          ),
        ],
      ),
    );
  }
}

class _Chats extends StatelessWidget {
  const _Chats();

  static String _vista(Mensaje? m) => m == null
      ? 'Sin mensajes todavía'
      : switch (m.tipo) {
          Tipo.voz => 'Nota de voz',
          Tipo.archivo => 'Archivo: ${m.texto}',
          Tipo.ubicacion => 'Ubicación',
          Tipo.sos => 'SOS: ${m.texto}',
          _ => m.texto,
        };

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context);
    final chats = c.nodo.chats();
    return Column(
      children: [
        const EstadoRed(),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 96),
            itemCount: chats.length,
            itemBuilder: (context, i) {
              final r = chats[i];
              final solicitud = r.contacto?.estado == EstadoContacto.solicitud;
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                leading: Avatar(r.chat),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(r.titulo, overflow: TextOverflow.ellipsis, style: letra(17, peso: 600)),
                    ),
                    if (r.contacto?.verificado ?? false)
                      const Padding(
                        padding: EdgeInsets.only(left: 6),
                        child: Icon(Icons.verified_user, size: 16, color: Tono.wifi),
                      ),
                  ],
                ),
                subtitle: Text(
                  solicitud ? 'Quiere hablar contigo' : _vista(r.ultimo),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: letra(15, color: solicitud ? Tono.radio : Tono.tenue),
                ),
                trailing: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (r.ultimo != null) Text(hora(r.ultimo!.creado), style: letra(13, color: Tono.tenue)),
                    if (r.sinLeer > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Badge(label: Text('${r.sinLeer}')),
                      ),
                  ],
                ),
                onTap: () => ir(context, PantallaChat(r.chat)),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Imagen de una conversación: ondas para personas, icono para grupos y canales.
class Avatar extends StatelessWidget {
  const Avatar(this.chat, {this.lado = 46, super.key});
  final String chat;
  final double lado;

  @override
  Widget build(BuildContext context) => chat.startsWith('c:')
      ? HuellaVisual(chat.substring(2), lado: lado)
      : CircleAvatar(
          radius: lado / 2,
          backgroundColor: Tono.relieve,
          child: Icon(chat.startsWith('g:') ? Icons.group_outlined : Icons.tag, color: Tono.claro, size: lado * .5),
        );
}

String hora(DateTime d) {
  final ahora = DateTime.now();
  final hoy = d.day == ahora.day && d.month == ahora.month && d.year == ahora.year;
  String dos(int n) => n.toString().padLeft(2, '0');
  return hoy ? '${dos(d.hour)}:${dos(d.minute)}' : '${d.day}/${d.month}';
}
