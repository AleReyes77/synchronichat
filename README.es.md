# Synchronichat

[English](README.md)

Mensajería cifrada que sigue funcionando **sin Internet ni señal de teléfono**. Los mensajes saltan de teléfono en
teléfono por Bluetooth, Wi-Fi local, Wi-Fi Direct o una radio LoRa externa, y la app elige el camino sola. No hay
cuenta, número, correo ni servidor: tu identidad son claves que se crean en tu teléfono.

> **Es un prototipo (0.1.0).** Nadie externo ha auditado el protocolo, y falta probarlo en muchos modelos de teléfono y
> con radios LoRa reales. No reemplaza a los servicios de emergencia. No le confíes tu vida.

## Qué hace

- **Red mesh con mula digital.** Si la persona está lejos, los teléfonos cercanos cargan el mensaje sellado hasta
  encontrarla, durante 7 días como máximo. No pueden leerlo ni saber quién lo envió.
- **Cifrado de extremo a extremo** con X3DH y Double Ratchet de cabeceras cifradas, sobre libsodium.
- **Verificación sin Internet:** escanear un QR en persona o comprobar cuatro palabras dictadas por radio.
- **SOS:** mantén pulsado 2 segundos y tu posición GPS sale cifrada hacia tus contactos de confianza, con actualizaciones.
- **Grupos privados, canales públicos, notas de voz, archivos pequeños, ubicación en vivo y mensajes que se borran.**
- **Mapa sin conexión** con los países incluidos; para más detalle, agrega tus archivos MBTiles.
- **Diagnóstico:** mapa de nodos, estado de cada medio y qué espera cada mensaje.

## Cómo viaja un mensaje

```mermaid
flowchart LR
  A[Ana escribe] --> B[Comprimir] --> C[Cifrar para Beto] --> D[(Buzón cifrado)]
  D --> E{¿Quién está cerca?}
  E -->|Beto| F[Entrega directa]
  E -->|Alguien que alcanza a Beto| G[Se lo da a esa persona]
  E -->|Otra persona| H[Le da unas pocas copias]
  E -->|Nadie| D
  F & G & H --> I[Beto lo abre] --> J[El acuse vuelve y borra cada copia]
```

## Pruébala

Necesitas Android 10 o posterior. Con dos teléfonos ya puedes conversar; con tres se ve cómo uno retransmite a los otros.

1. Compila el APK (abajo) o descárgalo de la última ejecución de
   [Pruebas y APK](https://github.com/AleReyes77/synchronichat/actions/workflows/ci.yml).
2. Instálalo en los dos teléfonos, crea un nombre en cada uno y escanéense el QR desde **Mi código**.
3. Activa el modo avión, vuelve a encender el Bluetooth y escribe.

Si solo tienes un teléfono, enciende un segundo nodo en tu computadora, en la misma Wi-Fi:
`dart run herramientas/nodo_pc.dart --eco`.

## Compilar

```
flutter pub get
flutter test
flutter build apk --release
```

La instalación sin Android Studio está explicada paso a paso en [docs/INSTALAR.md](docs/INSTALAR.md).

## Carpetas

| Carpeta | Qué contiene |
| --- | --- |
| `lib/nucleo` | El núcleo en Dart puro: cifrado, paquetes, rutas y base de datos. No sabe nada de pantallas ni de Android. |
| `lib/nucleo/transportes` | Wi-Fi local y radio LoRa. |
| `lib/plataforma` | El puente con Android. |
| `lib/interfaz` | Las pantallas. |
| `android/app/src/main/kotlin` | Bluetooth LE, Wi-Fi Direct, USB, GPS, voz y la bóveda de claves. |
| `test`, `integration_test` | Redes simuladas, vectores oficiales de cifrado y un recorrido en un Android emulado. |

## Límites conocidos

- Solo Android. iOS restringe el Bluetooth en segundo plano y exige una Mac para compilar.
- La red solo funciona donde haya otros teléfonos con la app. El Bluetooth alcanza decenas de metros.
- La radio funciona con placas LoRa que tengan el firmware RNode. Usa la frecuencia permitida en tu país.
- Quien grabe el aire puede saber que alguien usa Synchronichat, pero no quién ni qué dice.
- Si pierdes el teléfono o usas **Borrar todo**, la identidad no se recupera.

## Seguridad

Reporta los fallos en privado: mira [SECURITY.md](SECURITY.md), que también explica de qué protege y de qué no.

## Licencia

[AGPL-3.0](LICENSE). La letra Atkinson Hyperlegible se usa con la [SIL Open Font License](assets/fuentes/OFL.txt). Los
contornos de los países son de Natural Earth (dominio público). La lista de palabras es la BIP-39 en español (MIT).
