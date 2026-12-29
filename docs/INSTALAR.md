# Instalar lo necesario, sin Android Studio

Para usar VS Code y compilar el APK en Windows hacen falta cuatro cosas. Si ya tienes alguna, salta ese paso.

| Qué | Para qué | Espacio |
| --- | --- | --- |
| Git | Lo usa Flutter por dentro | 0,3 GB |
| JDK 17 o 21 | Ejecuta Gradle, que arma el APK | 0,3 GB |
| Android SDK (línea de comandos) | Herramientas de Android | 1,5 GB |
| Flutter 3.50 | La app | 3 GB |

Los comandos son para PowerShell. Cambia las rutas si las tuyas son otras.

## 1. Flutter

1. Descarga [flutter_windows_3.50.4-stable.zip](https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.50.4-stable.zip) (1,8 GB).
2. Comprueba que llegó intacto. Debe mostrar `E0A7CFFFF696D6ECB906D4D67B1366A2B35889927F833C47AA994266693BECE2`:

```powershell
(Get-FileHash "$HOME\Downloads\flutter_windows_3.50.4-stable.zip").Hash
```

3. Descomprímelo en `C:\src`:

```powershell
New-Item -ItemType Directory -Force C:\src; tar -xf "$HOME\Downloads\flutter_windows_3.50.4-stable.zip" -C C:\src
```

4. Agrégalo al PATH de tu usuario:

```powershell
[Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path','User').TrimEnd(';') + ';C:\src\flutter\bin', 'User')
```

> Muchas guías usan `setx PATH "$env:PATH;..."`. Evítalo: mezcla el PATH del sistema con el tuyo y lo corta a 1024
> letras, con lo que otros programas dejan de encontrarse.

Cierra VS Code por completo y vuelve a abrirlo para que vea el cambio.

## 2. Java y Android SDK

Si ya los tienes, dile a Flutter dónde están:

```powershell
flutter config --jdk-dir "C:\ruta\al\jdk" --android-sdk "C:\ruta\al\Sdk"
```

Si no los tienes, instala el [JDK 17 de Temurin](https://adoptium.net/temurin/releases/?version=17) y las
[command-line tools de Android](https://developer.android.com/studio#command-line-tools-only), descomprimidas en
`Sdk\cmdline-tools\latest`. Luego:

```powershell
sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0"
```

Acepta las licencias y revisa que todo esté en orden (Android Studio y Visual Studio pueden faltar):

```powershell
flutter doctor --android-licenses
```

```powershell
flutter doctor
```

## 3. VS Code

Abre la carpeta del proyecto y acepta las extensiones recomendadas (**Flutter** y **Dart**).

## 4. Compilar

```powershell
flutter pub get
```

```powershell
flutter build apk --release
```

El APK queda en `build\app\outputs\flutter-apk\app-release.apk`. La primera vez tarda más, porque baja las bibliotecas.

Para instalarlo por cable: en el teléfono activa **Opciones de desarrollador → Depuración USB**, conéctalo y ejecuta
`flutter install`. También puedes copiar el APK al teléfono y abrirlo.

## Si tu antivirus revisa las conexiones seguras

Algunos, como Avast, cambian los certificados y Gradle falla con `PKIX path building failed`. No desactives el
antivirus: agrega estas dos líneas a `C:\Users\TU_USUARIO\.gradle\gradle.properties`, para que Java use los certificados
de Windows:

```
systemProp.javax.net.ssl.trustStoreType=Windows-ROOT
systemProp.javax.net.ssl.trustStore=NUL
```

## Pruebas y nodo en la computadora

Las pruebas usan libsodium. En Windows se baja una sola vez:

```powershell
powershell -ExecutionPolicy Bypass -File herramientas/preparar-windows.ps1
```

```powershell
flutter test
```

Con la computadora y el teléfono en la misma Wi-Fi, este comando enciende un segundo participante que responde solo:

```powershell
dart run herramientas/nodo_pc.dart --eco
```

## Tu propia firma

Sin configurar nada, el APK se firma con una clave de pruebas de tu computadora. Android solo actualiza una app si la
firma es la misma, así que antes de compartirla crea tu clave y guárdala en un lugar seguro. Si la pierdes, nadie podrá
actualizar sin desinstalar, y al desinstalar se pierde la identidad.

```powershell
keytool -genkeypair -v -keystore "$HOME\synchronichat.jks" -keyalg RSA -keysize 4096 -validity 10000 -alias synchronichat
```

Después crea `android/key.properties`, que Git ya ignora:

```
storeFile=C:/Users/TU_USUARIO/synchronichat.jks
storePassword=…
keyAlias=synchronichat
keyPassword=…
```
