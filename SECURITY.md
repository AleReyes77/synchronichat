# Política de seguridad

## Reportar un fallo

No abras un *issue* público: así el fallo quedaría a la vista antes de arreglarse. Usa el canal privado de GitHub:
[Reportar en privado](https://github.com/AleReyes77/synchronichat/security/advisories/new).

Cuenta qué versión probaste, los pasos para repetirlo y qué podría lograr un atacante. Recibirás una primera respuesta en
un plazo de 7 días. Prueba solo con tus propios teléfonos.

## Estado

Nadie externo ha auditado el protocolo. Usa piezas públicas y estudiadas, pero la forma de unirlas es propia.

## De qué protege

| Amenaza | Defensa |
| --- | --- |
| Leer un mensaje en el camino | XChaCha20-Poly1305, con una clave distinta por mensaje (X3DH y Double Ratchet) |
| Robar claves hoy para leer lo de ayer | Cada clave se destruye al usarse |
| Hacerse pasar por otra persona | La identidad es la huella de sus claves. Se comprueba con QR o con 4 palabras |
| Cambiar un mensaje | Un solo bit distinto y no abre |
| Repetir un mensaje viejo | Cada paquete se acepta una vez y caduca |
| Saber quién habla con quién | El remitente viaja cifrado. El destinatario se marca con una pista que cambia cada día |
| Adivinar por el tamaño | Los mensajes se rellenan a tamaños fijos |
| Seguir a una persona por su Bluetooth | El identificador es al azar y cambia en cada arranque |
| Inundar la red | Límite de velocidad por vecino, cupos de espacio y tope de saltos |
| Quedarse con el teléfono | Base de datos cifrada con una clave que guarda el chip de seguridad, bloqueo y borrado de emergencia |

## De qué no protege

- De un teléfono infectado o desbloqueado en manos de otro.
- De quien ya tiene tu tarjeta de contacto: puede calcular tu pista del día y notar que pasó un mensaje para ti, aunque no leerlo.
- De un contacto que copie o fotografíe lo que le escribes.
- De interferencias: quien bloquee la frecuencia bloquea la red.
- De quien no verificas: hasta que escanees su QR o compruebes sus palabras, no sabes quién es.

## Cómo se protege el repositorio

- Los commits van firmados y cada cambio pasa por análisis, pruebas y un recorrido en un Android emulado.
- Las herramientas externas están fijadas por su huella exacta, y Dependabot vigila las bibliotecas.
