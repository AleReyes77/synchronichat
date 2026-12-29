import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:synchronichat/interfaz/central.dart';
import 'package:synchronichat/interfaz/pantallas/contactos.dart';
import 'package:synchronichat/main.dart';
import 'package:synchronichat/nucleo/almacen.dart';
import 'package:synchronichat/nucleo/modelos.dart';
import 'package:synchronichat/nucleo/nodo.dart';

import 'apoyo.dart';

void main() {
  late RelojFalso reloj;
  late Central central;

  setUp(() {
    // Sin Android, el puente responde que no hay nada.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('synchronichat/eventos'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    reloj = RelojFalso()..ahora = DateTime.now();
    central = Central(Nodo(Almacen.enMemoria(), reloj: reloj.leer));
  });

  /// Pantalla del tamaño de un teléfono común.
  void telefono(WidgetTester t) {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
  }

  /// Las claves de canales se calculan en otro hilo, que el reloj de las pruebas de pantalla no ve.
  Future<void> esperar(WidgetTester t, bool Function() listo) async {
    for (var i = 0; i < 200 && !listo(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    }
    expect(listo(), isTrue);
    await t.pump();
  }

  testWidgets('primer uso: crear identidad, agregar a alguien y escribirle', (t) async {
    telefono(t);
    await t.pumpWidget(AppSynchronichat(central: central));
    await t.pump();
    expect(find.text('Crear mi identidad'), findsOneWidget);

    // Sin nombre no deja seguir, y lo explica.
    await t.ensureVisible(find.byKey(const Key('crear')));
    await t.pump();
    await t.tap(find.byKey(const Key('crear')));
    await t.pump();
    expect(find.text('Escribe un nombre para continuar.'), findsOneWidget);

    central.nodo.crearIdentidad('Ana');
    await esperar(t, () => central.nodo.canales.isNotEmpty);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Chats'), findsOneWidget);
    expect(find.textContaining('Nadie cerca'), findsOneWidget);

    final beto = (await t.runAsync(() => persona('Beto', reloj)))!;
    central.nodo.agregarContacto(beto.miTarjeta, enPersona: true);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Beto'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Identidad verificada'), findsOneWidget);
    await t.enterText(find.byKey(const Key('texto')), 'Hola');
    await t.pump();
    await t.tap(find.byKey(const Key('enviar')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Hola'), findsOneWidget);
    expect(find.text('Esperando'), findsOneWidget);
    expect(central.nodo.mensajes('c:${beto.miId}').single.estado, EstadoMensaje.pendiente);

    await t.runAsync(cerrarPersonas);
  });

  testWidgets('todas las pantallas se dibujan sin errores, también con letra grande', (t) async {
    telefono(t);
    central.nodo.crearIdentidad('Ana');
    await esperar(t, () => central.nodo.canales.isNotEmpty);
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(AppSynchronichat(central: central));
    await t.pump(const Duration(seconds: 1));
    for (final pestana in ['Red', 'SOS', 'Chats']) {
      await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(pestana)));
      await t.pump(const Duration(milliseconds: 600));
      expect(t.takeException(), isNull, reason: pestana);
    }
    for (final boton in ['Mi código', 'Ajustes']) {
      await t.tap(find.byTooltip(boton));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull, reason: boton);
      await t.tap(find.byType(BackButton));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }
    await t.tap(find.byKey(const Key('nuevo')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(NuevaConversacion), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
