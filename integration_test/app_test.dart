// Recorre la app instalada en Android y habla con un nodo real que corre en la computadora.
// Se ejecuta con herramientas/prueba-emulador.sh.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:synchronichat/interfaz/central.dart';
import 'package:synchronichat/interfaz/pantallas/chat.dart';
import 'package:synchronichat/interfaz/pantallas/inicio.dart';
import 'package:synchronichat/main.dart' as app;
import 'package:synchronichat/nucleo/modelos.dart';
import 'package:synchronichat/plataforma/puente.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('un teléfono y una computadora se escriben sin Internet', (t) async {
    /// Deja pasar tiempo real mientras la pantalla se sigue dibujando.
    Future<void> pausa([int ms = 900]) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> hasta(bool Function() listo, String motivo) async {
      for (var i = 0; i < 400 && !listo(); i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final visto = [for (final x in t.widgetList<Text>(find.byType(Text))) x.data].nonNulls.take(12).join(' | ');
      expect(listo(), isTrue, reason: '$motivo. En pantalla: $visto');
    }

    /// Avisa al programa de la computadora que tome una foto de la pantalla.
    Future<void> captura(String nombre) async {
      await pausa();
      debugPrint('CAPTURA:$nombre');
      await pausa(2500);
    }

    Future<void> tocar(Finder f) async {
      await t.ensureVisible(f);
      await pausa(300);
      await t.tap(f);
      await pausa();
    }

    Finder pestana(String s) => find.descendant(of: find.byType(NavigationBar), matching: find.text(s));

    app.main();
    await hasta(() => find.byKey(const Key('alias')).evaluate().isNotEmpty, 'no abrió la bienvenida');
    final c = Central.de(t.element(find.byKey(const Key('alias'))));
    // Android no deja capturar pantallas protegidas: se quita la protección solo para esta prueba.
    c.nodo.ponerOpcion('segura', false);
    await c.aplicarPantallaSegura();

    await t.enterText(find.byKey(const Key('alias')), 'Ana');
    FocusManager.instance.primaryFocus?.unfocus();
    await captura('01-bienvenida');
    await tocar(find.byKey(const Key('crear')));
    await hasta(() => find.byType(Inicio).evaluate().isNotEmpty, 'no creó la identidad');

    // Conexión por dirección: 10.0.2.2 es la computadora vista desde el emulador.
    await tocar(pestana('Red'));
    await tocar(find.byKey(const Key('ip')));
    await t.enterText(find.byType(TextField), '10.0.2.2:47474');
    await tocar(find.text('Conectar'));
    await hasta(() => c.nodo.red.vecinos.isNotEmpty, 'no se conectó con la computadora');
    await captura('02-red');

    // La computadora eligió aparecer en "Personas cerca".
    await tocar(pestana('Chats'));
    await hasta(() => c.nodo.cercanos.isNotEmpty, 'no vio a la computadora');
    await tocar(find.byKey(const Key('nuevo')));
    await captura('03-nuevo');
    await tocar(find.text('Laptop'));
    await hasta(() => find.byType(PantallaChat).evaluate().isNotEmpty, 'no abrió el chat');

    for (final texto in ['Hola, ¿me lees sin Internet?', 'El puente está bloqueado, voy por el norte']) {
      await t.enterText(find.byKey(const Key('texto')), texto);
      await pausa(300);
      await tocar(find.byKey(const Key('enviar')));
    }
    final chat = c.nodo.contactos.values.single.chat;
    await hasta(() {
      final m = c.nodo.mensajes(chat);
      return m.where((x) => !x.mio).length >= 2 &&
          m.where((x) => x.mio).every((x) => x.estado == EstadoMensaje.entregado);
    }, 'no llegó la respuesta de la computadora');
    final u = await c.miUbicacion();
    expect(u.latitud, closeTo(12.1328, .01), reason: 'GPS del emulador');
    c.nodo.enviarUbicacion(chat, u);
    FocusManager.instance.primaryFocus?.unfocus();
    await captura('04-chat');

    await t.tap(find.byType(BackButton));
    await pausa();
    await captura('05-chats');
    await tocar(find.byTooltip('Mi código'));
    await pausa(3000);
    await captura('06-mi-codigo');
    await t.tap(find.byType(BackButton));
    await pausa();
    await tocar(pestana('Mapa'));
    await tocar(find.byTooltip('Dónde estoy'));
    await pausa(3000);
    await captura('07-mapa');
    await tocar(pestana('SOS'));
    await captura('08-sos');
    await tocar(find.byTooltip('Ajustes'));
    await captura('09-ajustes');

    // Lo guardado en el teléfono está cifrado: el archivo no empieza como una base SQLite normal.
    final carpeta = await Puente.pedir<String>('carpeta');
    final inicio = await File('$carpeta/synchronichat.db').openRead(0, 15).first;
    expect(String.fromCharCodes(inicio), isNot('SQLite format 3'));
  });
}
