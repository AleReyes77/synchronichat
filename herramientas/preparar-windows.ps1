# Baja libsodium para Windows, que usan las pruebas y el nodo de la computadora.
# La app del teléfono no la necesita: ya trae la suya. Uso, desde la carpeta del proyecto:
#   powershell -ExecutionPolicy Bypass -File herramientas/preparar-windows.ps1
$ErrorActionPreference = 'Stop'
$version = '1.0.23'
$huella = 'a0d6370aa78c7fc5b6c9e791cf74aaa9cdef2788e3ca0a9b4c1db43785ec1ece'
$paquete = Join-Path $env:TEMP "libsodium-$version.zip"
Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/libsodium/$version/libsodium.$version.nupkg" -OutFile $paquete

# Si el archivo no es exactamente el esperado, no se usa.
if ((Get-FileHash $paquete -Algorithm SHA256).Hash -ne $huella) { throw 'La descarga no coincide con la huella esperada.' }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($paquete)
try {
    $dll = $zip.GetEntry('runtimes/win-x64/native/libsodium.dll')
    [IO.Compression.ZipFileExtensions]::ExtractToFile($dll, (Join-Path $PSScriptRoot 'libsodium.dll'), $true)
} finally {
    $zip.Dispose()
}
Write-Host 'Listo: herramientas/libsodium.dll'
