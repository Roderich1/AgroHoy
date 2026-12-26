# Compilación Android de producción

## Firma local o automatizada

Gradle no firma una compilación `release` con la llave de depuración. Selecciona expresamente **una** fuente antes de compilar. Las modalidades `debug` y `profile` no requieren una fuente de firma de producción.

- **Automatización:** inyecta `AGROHOY_SIGNING_SOURCE=env` junto con `AGROHOY_SIGNING_STORE_FILE`, `AGROHOY_SIGNING_STORE_PASSWORD`, `AGROHOY_SIGNING_KEY_ALIAS` y `AGROHOY_SIGNING_KEY_PASSWORD` en el entorno del proceso de compilación. Usa el almacén de secretos del entorno de ejecución y un keystore de carga accesible solo para ese proceso.
- **Equipo local:** copia [`android/key.properties.example`](../android/key.properties.example) a `android/key.properties`, completa los cuatro campos y selecciona `AGROHOY_SIGNING_SOURCE=file` (en PowerShell: `$env:AGROHOY_SIGNING_SOURCE = 'file'`). Una ruta relativa de `storeFile` se resuelve desde `android/`.

No se mezclan fuentes: una configuración incompleta se rechaza incluso si la otra está completa. No subas el archivo completo, el keystore ni sus contraseñas al repositorio, a los logs ni a un servicio externo. En CI evita volcar el entorno y no habilites cachés de configuración compartidas para estas tareas. Utiliza la llave de carga aprobada para la aplicación; indicar un archivo legible no verifica el alias, la contraseña ni el certificado. Retira las variables de firma del entorno al terminar.

## Comandos locales

Desde la raíz del repositorio, tras configurar SDK y firma:

```sh
flutter build apk --release --split-per-abi
flutter build appbundle --release
```

- APKs: `build/app/outputs/flutter-apk/*-release.apk`. Registra el tamaño de cada ABI; la referencia de 20–25 MB del roadmap no es un resultado medido.
- AAB: `build/app/outputs/bundle/release/app-release.aab`. Generar el archivo no lo publica.
- Comprueba cada APK con `apksigner verify --print-certs <apk>` (Android SDK Build Tools) y el AAB con `jarsigner -verify -verbose -certs <aab>` (JDK). Contrasta el certificado con el de carga aprobado antes de compartir el artefacto.

Referencias oficiales: [compilar y firmar con Flutter](https://docs.flutter.dev/deployment/android), [verificar APK con apksigner](https://developer.android.com/tools/apksigner).

## Aceptación en dispositivo físico

Usa un equipo de prueba y una campaña ficticia. Registra modelo, versión Android, ABI, versión de AgroHoy y resultado por caso. La prueba no implica publicar en Play Store.

- [ ] Instalar la variante release para la ABI del equipo; abrir en claro y oscuro y comprobar los accesos rápidos bajo luz intensa.
- [ ] Capturar una foto desde Compras y Ventas; comprobar imagen guardada y rotación. Repetir con permiso de cámara denegado y recuperado desde ajustes.
- [ ] Girar el dispositivo durante el formulario; comprobar que un borrador no confirmado no genera registros duplicados y que el teclado admite coma y punto.
- [ ] En modo avión, crear y verificar datos sintéticos. Cerrar y reabrir la app; comprobar persistencia de montos, inventario y adjuntos.
- [ ] Exportar un respaldo ZIP con adjuntos a almacenamiento externo; importar en una instalación/equipo de prueba separado y verificar relación campaña–productor, cantidades y fotos. No restaurar sobre datos reales.
- [ ] Generar y abrir un PDF en el visor del equipo: validar tildes, `ñ`, símbolos y legibilidad de los totales.

No se considera verificada la entrega de producción si falta la compilación firmada, la comprobación del certificado o la aceptación en dispositivo físico.
