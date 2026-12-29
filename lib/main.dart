/// Punto de entrada de Synchronichat.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'interfaz/central.dart';
import 'interfaz/pantallas/bienvenida.dart';
import 'interfaz/pantallas/inicio.dart';
import 'interfaz/tema.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AppSynchronichat());
}

class AppSynchronichat extends StatefulWidget {
  const AppSynchronichat({this.central, super.key});

  /// En las pruebas se entrega una central ya armada. En el teléfono se abre sola.
  final Central? central;

  @override
  State<AppSynchronichat> createState() => _AppSynchronichatState();
}

class _AppSynchronichatState extends State<AppSynchronichat> with WidgetsBindingObserver {
  Central? _central;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_abrir());
  }

  Future<void> _abrir() async {
    try {
      final c = widget.central ?? await Central.abrir();
      setState(() => _central = c);
      await c.aplicarPantallaSegura();
      if (await c.desbloquear() && widget.central == null) await c.encender();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState estado) {
    final c = _central;
    if (c == null) return;
    c.enPantalla = estado == AppLifecycleState.resumed;
    // Al salir de la app se vuelve a pedir la huella o el PIN.
    if (estado == AppLifecycleState.paused && c.nodo.opcion('bloqueo')) setState(() => c.desbloqueada = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _central;
    final app = MaterialApp(
      title: 'Synchronichat',
      debugShowCheckedModeBanner: false,
      theme: temaApp(),
      locale: const Locale('es'),
      supportedLocales: const [Locale('es')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: c == null ? _Espera(_error) : const _Puerta(),
      // El candado va por encima de todas las pantallas, incluso de un chat abierto.
      builder: (context, hijo) => Stack(children: [hijo!, if (c != null) const _Cerradura()]),
    );
    return c == null ? app : Alcance(central: c, child: app);
  }
}

/// Decide qué mostrar: la bienvenida o la app.
class _Puerta extends StatelessWidget {
  const _Puerta();

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context);
    if (c.nodo.yo == null) return const Bienvenida();
    return const Inicio();
  }
}

class _Cerradura extends StatelessWidget {
  const _Cerradura();

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context);
    if (!c.nodo.opcion('bloqueo') || c.desbloqueada) return const SizedBox.shrink();
    return Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_outline, size: 48, color: Tono.tenue),
            const SizedBox(height: 16),
            Text('Synchronichat está bloqueado', style: letra(18, peso: 600)),
            const SizedBox(height: 24),
            FilledButton(
                onPressed: () async {
                  if (await c.desbloquear() && !c.encendida) await c.encender();
                },
                child: const Text('Desbloquear')),
          ]),
        ),
      );
  }
}

class _Espera extends StatelessWidget {
  const _Espera(this.error);
  final Object? error;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: error == null
                ? const CircularProgressIndicator()
                : Text('No se pudo abrir Synchronichat.\n\n$error', textAlign: TextAlign.center),
          ),
        ),
      );
}
