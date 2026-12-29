/// Privacidad, energía y seguridad.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../central.dart';
import '../tema.dart';

class Ajustes extends StatelessWidget {
  const Ajustes({super.key});

  @override
  Widget build(BuildContext context) {
    final c = Central.de(context), nodo = c.nodo;
    Widget opcion(String clave, String titulo, String detalle, {Future<void> Function()? luego}) => SwitchListTile(
      key: Key('op.$clave'),
      title: Text(titulo),
      subtitle: Text(detalle, style: letra(14, color: Tono.tenue)),
      value: nodo.opcion(clave),
      onChanged: (v) => intentar(context, () async {
        nodo.ponerOpcion(clave, v);
        await luego?.call();
      }),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Seccion(
            'Identidad',
            hijos: [
              ListTile(
                leading: HuellaVisual(nodo.miId, lado: 40),
                title: Text(nodo.yo?.alias ?? ''),
                subtitle: const Text('Toca para cambiar tu nombre'),
                onTap: () => intentar(context, () async {
                  final t = await pedirTexto(context, 'Tu nombre', inicial: nodo.yo!.alias);
                  if (t != null) nodo.cambiarAlias(t);
                }),
              ),
            ],
          ),
          Seccion(
            'Privacidad',
            hijos: [
              opcion('visible', 'Aparecer en «Personas cerca»', 'Quien esté a tu lado verá tu nombre.'),
              opcion('rutas', 'Guardar el recorrido', 'Anota por qué medio y cuántos teléfonos pasó cada mensaje.'),
              opcion('oirSos', 'Escuchar el canal de emergencias', 'Recibe pedidos de ayuda abiertos de desconocidos.'),
            ],
          ),
          Seccion(
            'Seguridad',
            hijos: [
              opcion(
                'bloqueo',
                'Bloquear la app',
                'Pide tu huella o PIN al abrirla.',
                luego: () async {
                  // Se comprueba ahora mismo que la persona puede desbloquearla.
                  c.desbloqueada = false;
                  if (nodo.opcion('bloqueo') && !await c.desbloquear()) nodo.ponerOpcion('bloqueo', false);
                },
              ),
              opcion(
                'segura',
                'Impedir capturas de pantalla',
                'También oculta la app en la lista de recientes.',
                luego: c.aplicarPantallaSegura,
              ),
            ],
          ),
          Seccion(
            'Red y batería',
            hijos: [
              opcion(
                'retransmitir',
                'Llevar mensajes de otros',
                'Tu teléfono los transporta cifrados, sin poder leerlos. Usa hasta 20 MB.',
              ),
              opcion(
                'segundoPlano',
                'Seguir con la app cerrada',
                'Muestra un aviso fijo mientras la red está encendida.',
                luego: c.encender,
              ),
              SwitchListTile(
                title: const Text('Ahorro de batería'),
                subtitle: Text('Busca a ratos: los mensajes tardan más.', style: letra(14, color: Tono.tenue)),
                value: c.ahorro,
                onChanged: (v) => c.ponerAhorro(v),
              ),
            ],
          ),
          Seccion(
            'Zona de peligro',
            hijos: [
              ListTile(
                leading: const Icon(Icons.delete_forever_outlined, color: Tono.alerta),
                title: const Text('Borrar todo'),
                subtitle: const Text('Destruye tu identidad, contactos y mensajes'),
                onTap: () => intentar(context, () async {
                  if (!await confirmar(
                    context,
                    'Borrar todo',
                    'Se destruye la clave de este teléfono. Nadie podrá recuperar tus mensajes ni tu identidad, '
                        'ni siquiera tú.',
                    'Borrar para siempre',
                    peligro: true,
                  )) {
                    return;
                  }
                  await c.borrarTodo();
                  await SystemNavigator.pop();
                }),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              'Synchronichat 0.1.0 · Sin cuentas, sin servidores, sin publicidad.',
              textAlign: TextAlign.center,
              style: letra(13, color: Tono.tenue),
            ),
          ),
        ],
      ),
    );
  }
}
