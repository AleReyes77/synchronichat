/// Agregar personas, verificar que son quienes dicen ser, y crear grupos y canales.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../nucleo/identidad.dart';
import '../../nucleo/modelos.dart';
import '../../nucleo/nodo.dart';
import '../central.dart';
import '../tema.dart';
import 'chat.dart';
import 'inicio.dart';

class NuevaConversacion extends StatelessWidget {
  const NuevaConversacion({super.key});

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context), nodo = c.nodo;
    final cercanos = nodo.cercanos;
    return Scaffold(
      appBar: AppBar(title: const Text('Nueva conversación')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Seccion(
            'Agregar a una persona',
            hijos: [
              ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('Escanear su código'),
                subtitle: const Text('Lo más seguro: queda verificada al instante'),
                onTap: () => ir(context, const _Escaner()),
              ),
              const Divider(indent: 56),
              ListTile(
                key: const Key('pegar'),
                leading: const Icon(Icons.content_paste),
                title: const Text('Pegar una tarjeta'),
                subtitle: const Text('Si te la mandaron como texto'),
                onTap: () => intentar(context, () async {
                  final t = await pedirTexto(context, 'Pega la tarjeta', pista: Tarjeta.prefijoQr, accion: 'Agregar');
                  if (t == null) return;
                  final n = nodo.agregarContacto(Tarjeta.deQr(t), enPersona: false);
                  if (context.mounted) unawaited(_abrir(context, n.chat));
                }),
              ),
            ],
          ),
          Seccion(
            'Personas cerca',
            hijos: [
              if (cercanos.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Aquí aparecen quienes estén cerca y hayan elegido mostrarse. '
                    '${nodo.visible ? 'Tú estás visible.' : 'Tú estás oculto: puedes cambiarlo en Ajustes.'}',
                    style: letra(15, color: Tono.tenue),
                  ),
                ),
              for (final t in cercanos)
                ListTile(
                  leading: HuellaVisual(t.idHex, lado: 40),
                  title: Text(t.alias),
                  subtitle: const Text('Sin verificar'),
                  trailing: const Icon(Icons.person_add_alt),
                  onTap: () => intentar(
                    context,
                    () async => unawaited(_abrir(context, nodo.agregarContacto(t, enPersona: false).chat)),
                  ),
                ),
            ],
          ),
          Seccion(
            'Hablar con varios',
            hijos: [
              ListTile(
                leading: const Icon(Icons.group_outlined),
                title: const Text('Grupo privado'),
                subtitle: const Text('Hasta 16 personas, cifrado para cada una'),
                onTap: () => ir(context, const EditarGrupo()),
              ),
              const Divider(indent: 56),
              ListTile(
                leading: const Icon(Icons.tag),
                title: const Text('Canal público'),
                subtitle: const Text('Lo lee quien sepa el nombre y la contraseña'),
                onTap: () => _canal(context, nodo),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Future<void> _abrir(BuildContext c, String chat) =>
      Navigator.of(c).pushReplacement(MaterialPageRoute<void>(builder: (_) => PantallaChat(chat)));

  Future<void> _canal(BuildContext context, Nodo nodo) => intentar(context, () async {
    final nombre = await pedirTexto(context, 'Nombre del canal', pista: 'rescate', accion: 'Seguir');
    if (nombre == null || !context.mounted) return;
    final clave = await pedirTexto(context, 'Contraseña del canal', pista: 'Vacía si es abierto', accion: 'Entrar');
    if (clave == null) return;
    final k = await nodo.unirseACanal(nombre, contrasena: clave);
    if (context.mounted) unawaited(_abrir(context, k.chat));
  });
}

/// Cámara para leer el QR de otra persona.
class _Escaner extends StatefulWidget {
  const _Escaner();

  @override
  State<_Escaner> createState() => _EscanerState();
}

class _EscanerState extends State<_Escaner> {
  bool _listo = false;

  void _leido(Nodo nodo, BarcodeCapture captura) {
    final t = captura.barcodes.firstOrNull?.rawValue;
    if (_listo || t == null) return;
    _listo = true;
    unawaited(
      intentar(context, () async {
        final n = nodo.agregarContacto(Tarjeta.deQr(t), enPersona: true);
        avisar(context, '${n.nombre} quedó verificado');
        await NuevaConversacion._abrir(context, n.chat);
      }).whenComplete(() => Future<void>.delayed(const Duration(seconds: 2), () => _listo = false)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo;
    return Scaffold(
      appBar: AppBar(title: const Text('Escanear código')),
      body: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          MobileScanner(
            onDetect: (b) => _leido(nodo, b),
            errorBuilder: (_, _) => const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No se pudo usar la cámara. Revisa su permiso en los ajustes de Android.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
          Container(
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Tono.noche, borderRadius: BorderRadius.circular(14)),
            child: const Text('Pide a la otra persona que abra «Mi código» y apunta la cámara.'),
          ),
        ],
      ),
    );
  }
}

/// Mi QR, mi huella visual y mis 4 palabras.
class MiCodigo extends StatelessWidget {
  const MiCodigo({super.key});

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo, t = nodo.miTarjeta;
    return Scaffold(
      appBar: AppBar(title: const Text('Mi código')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HuellaVisual(t.idHex, lado: 52),
              const SizedBox(width: 14),
              Flexible(child: Text(t.alias, style: letra(24, peso: 700))),
            ],
          ),
          const SizedBox(height: 20),
          Center(child: SizedBox(width: 300, child: CodigoQr(t.qr))),
          const SizedBox(height: 24),
          Text(
            'Tus 4 palabras',
            textAlign: TextAlign.center,
            style: letra(15, color: Tono.tenue),
          ),
          const SizedBox(height: 6),
          CuatroPalabras(t),
          const SizedBox(height: 8),
          Text(
            'Díctalas por radio o en persona para que comprueben que eres tú. No son secretas.',
            textAlign: TextAlign.center,
            style: letra(14, color: Tono.tenue),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: t.qr));
              if (context.mounted) avisar(context, 'Tarjeta copiada');
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copiar tarjeta como texto'),
          ),
        ],
      ),
    );
  }
}

/// Calcula las palabras en segundo plano porque a propósito es un cálculo lento.
class CuatroPalabras extends StatefulWidget {
  const CuatroPalabras(this.tarjeta, {super.key});
  final Tarjeta tarjeta;

  @override
  State<CuatroPalabras> createState() => _CuatroPalabrasState();
}

class _CuatroPalabrasState extends State<CuatroPalabras> {
  late final Future<List<String>> _palabras = Nodo.palabrasDe(widget.tarjeta);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _palabras,
    builder: (_, r) {
      final p = r.data;
      return Text(
        p == null ? 'Calculando…' : '${p[0]}  ${p[1]}\n${p[2]}  ${p[3]}',
        textAlign: TextAlign.center,
        style: letra(20, peso: 600, mono: true),
      );
    },
  );
}

class DetalleContacto extends StatelessWidget {
  const DetalleContacto(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo, c = nodo.contactos[id]!;
    final revocado = c.estado == EstadoContacto.revocado;
    return Scaffold(
      appBar: AppBar(title: Text(c.nombre)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SizedBox(height: 12),
          Center(child: HuellaVisual(c.id, lado: 110)),
          const SizedBox(height: 12),
          Text(
            revocado
                ? 'Contacto revocado'
                : c.verificado
                ? 'Identidad verificada'
                : 'Todavía no sabes si es quien dice ser',
            textAlign: TextAlign.center,
            style: letra(16, peso: 600, color: revocado ? Tono.alerta : (c.verificado ? Tono.wifi : Tono.radio)),
          ),
          if (!revocado)
            Seccion(
              'Verificación',
              hijos: [
                ListTile(
                  leading: const Icon(Icons.record_voice_over_outlined),
                  title: const Text('Comprobar por voz'),
                  subtitle: const Text('Que te dicte sus 4 palabras'),
                  onTap: () => intentar(context, () async {
                    final t = await pedirTexto(
                      context,
                      'Escribe las 4 palabras que te dicta',
                      pista: 'rio mesa faro luna',
                      accion: 'Comprobar',
                    );
                    if (t == null) return;
                    final ok = await nodo.verificarPorVoz(c, t);
                    if (context.mounted) {
                      avisar(
                        context,
                        ok
                            ? 'Coinciden: es ${c.nombre}'
                            : 'No coinciden. Alguien podría estar haciéndose pasar por ella.',
                      );
                    }
                  }),
                ),
              ],
            ),
          Seccion(
            'Opciones',
            hijos: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Cambiar cómo lo ves'),
                onTap: () async {
                  final t = await pedirTexto(context, 'Nombre para este contacto', inicial: c.nombre);
                  if (t != null) nodo.guardarContacto(c..apodo = limpiarNombre(t));
                },
              ),
              if (!revocado)
                SwitchListTile(
                  secondary: const Icon(Icons.health_and_safety_outlined),
                  title: const Text('Contacto de confianza'),
                  subtitle: const Text('Recibe tus alertas SOS'),
                  value: c.confianza,
                  onChanged: (v) => nodo.guardarContacto(c..confianza = v),
                ),
              ListTile(
                leading: Icon(revocado ? Icons.undo : Icons.link_off, color: revocado ? null : Tono.alerta),
                title: Text(revocado ? 'Volver a aceptar' : 'Revocar contacto'),
                subtitle: revocado
                    ? null
                    : const Text('Destruye las claves compartidas y deja de recibir sus mensajes'),
                onTap: () => intentar(context, () async {
                  if (revocado) {
                    nodo.agregarContacto(c.tarjeta, enPersona: false);
                  } else if (await confirmar(
                    context,
                    'Revocar a ${c.nombre}',
                    'Se le avisará y ya no podrán escribirse hasta que lo aceptes otra vez.',
                    'Revocar',
                    peligro: true,
                  )) {
                    nodo.revocar(c);
                  }
                }),
              ),
            ],
          ),
          Seccion(
            'Huella completa',
            hijos: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  [for (var i = 0; i < c.id.length; i += 4) c.id.substring(i, i + 4)].join(' ').toUpperCase(),
                  style: letra(16, mono: true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Crear un grupo, o cambiar quién está en uno existente.
class EditarGrupo extends StatefulWidget {
  const EditarGrupo({this.grupo, super.key});
  final Grupo? grupo;

  @override
  State<EditarGrupo> createState() => _EditarGrupoState();
}

class _EditarGrupoState extends State<EditarGrupo> {
  late final _nombre = TextEditingController(text: widget.grupo?.nombre);
  late final Set<String> _elegidos = {...?widget.grupo?.miembros};

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo;
    final gente = nodo.contactos.values
        .where((c) => c.estado == EstadoContacto.aceptado || _elegidos.contains(c.id))
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.grupo == null ? 'Grupo nuevo' : 'Miembros')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _nombre,
            enabled: widget.grupo == null,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Nombre del grupo'),
          ),
          if (gente.isEmpty) const Text('Primero agrega contactos.'),
          for (final c in gente)
            CheckboxListTile(
              secondary: HuellaVisual(c.id, lado: 38),
              title: Text(c.nombre),
              value: _elegidos.contains(c.id),
              onChanged: (v) => setState(() => v! ? _elegidos.add(c.id) : _elegidos.remove(c.id)),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => intentar(context, () async {
              final lista = _elegidos.where((x) => x != nodo.miId).toList();
              final g = widget.grupo;
              if (g != null) {
                nodo.cambiarMiembros(g, lista);
                Navigator.pop(context);
              } else {
                unawaited(NuevaConversacion._abrir(context, nodo.crearGrupo(_nombre.text, lista).chat));
              }
            }),
            child: Text(widget.grupo == null ? 'Crear grupo' : 'Guardar'),
          ),
        ],
      ),
    );
  }
}

class DetalleGrupo extends StatelessWidget {
  const DetalleGrupo(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    final nodo = Central.de(context).nodo, g = nodo.grupo(id);
    if (g == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Ya no estás en este grupo.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(g.nombre)),
      body: ListView(
        children: [
          Seccion(
            '${g.miembros.length} personas',
            hijos: [
              for (final m in g.miembros)
                ListTile(
                  leading: HuellaVisual(m, lado: 38),
                  title: Text(nodo.nombreDe(m)),
                  subtitle: m == g.admin ? const Text('Creó el grupo') : null,
                ),
            ],
          ),
          if (g.admin == nodo.miId)
            Padding(
              padding: const EdgeInsets.all(16),
              child: OutlinedButton(
                onPressed: () => ir(context, EditarGrupo(grupo: g)),
                child: const Text('Cambiar miembros'),
              ),
            ),
        ],
      ),
    );
  }
}
