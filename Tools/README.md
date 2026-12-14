# Herramientas de desarrollo

Ejecuta estos comandos desde la raíz con Xcode seleccionado. El paquete Swift no requiere dependencias de terceros.

| Comando | Resultado |
| --- | --- |
| `Tools/check mac` | Compila Studio en Debug para Apple Silicon con firma local |
| `Tools/check ios` | Comprueba Capture para iPhone sin firmar ni instalar |
| `Tools/check test` | Ejecuta XCTest en macOS. Requiere Metal y TCP 47192 disponible para las pruebas locales |
| `Tools/check smoke` | Genera una superficie PLY si falta y valida proyección, cámara, estado, controles e historial |
| `Tools/environment` | Muestra versiones y recursos locales. Revisa la salida antes de compartirla |

El directorio de compilación predeterminado es `Builds/DerivedData`. Para cambiarlo define `PLX_DERIVED_DATA` con una ruta absoluta. `Tools/project.py` regenera el proyecto Xcode y los dos plist. Revisa las diferencias de firma y permisos antes de sustituir ajustes locales.

## Pruebas opcionales de sesiones físicas

Dos pruebas se omiten si no se especifican sus directorios. Usa carpetas temporales nuevas y copias de sesiones. El primer caso espera `SampleA.parallax` y `SampleB.parallax` con 2 a 120 fotogramas solapados. El segundo espera una sala derivada llamada `Sala-SampleA.parallax`. Las pruebas escriben sus resultados en esos directorios.

```sh
PLX_ROOM="$PWD/Builds/QA" PLX_DEMO="$PWD/Builds/Movie" Tools/check test
```

Para ensayar los efectos con un PLY alternativo, ejecuta `Tools/check smoke /ruta/escena.ply`. El ensayo supone geometría visible cerca de la cámara inicial y del centro de los efectos. Una nube arbitraria puede quedar fuera del encuadre.

## Reconstrucción y visor portátil

Instala el entorno opcional según el [README](../README.md). El motor se puede ejecutar sin la interfaz. Usa rutas nuevas para las salidas.

```sh
Builds/RoomEnv/bin/python -I -u Tools/Room360/engine/reconstruct.py toma.parallax escena.ply
Builds/RoomEnv/bin/python Tools/Room360/package.py escena.ply escena.html
```

El visor HTML necesita WebGL 2 y contiene todos los puntos. El empaquetador espera un PLY binario XYZ RGB, con Y hacia arriba y coordenadas entre −32 y 32 m. Cuantiza las posiciones a milímetros solo para este visor. La visualización nativa conserva Float32.

## Diagnóstico

- `Tools/probe.py` requiere compilaciones instrumentadas con la condición Swift PLX_PROBE en ambos destinos, el iPhone emparejado y desbloqueado y Capture instalado. Recibe el identificador del dispositivo y la IPv4 del Mac. Ajusta el identificador de Capture si cambió la firma. Utiliza únicamente dispositivos propios en una LAN de confianza.
- `Tools/stream_summary.py` resume registros PLX RX. `Tools/review.py` recibe dos registros con al menos dos muestras cada uno y la carpeta de una exportación Comparación RGB-D. Genera Revision.html.
- `Tools/Sala.html` es una plantilla para comparar exportaciones locales. Sitúala junto a Original.png, Capas.png, Barrido.png, Planta.png, Paso.png, Recorrido.mov y Scene.ply.
