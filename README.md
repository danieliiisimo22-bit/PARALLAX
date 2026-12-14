# PARALLAX

Estudio de vídeo espacial para capturar color y profundidad, reconstruir nubes de puntos y dirigir una cámara virtual. **Capture** transmite desde un iPhone con LiDAR. **Studio** recibe, graba, edita y renderiza en un Mac. Ambos pueden trabajar en la red local.

![Escena sintética renderizada con Metal](Fixtures/Points.png)

## Inicio rápido en Mac

Se necesita un Mac con Apple Silicon, Metal, macOS 14 o posterior y Xcode con soporte para grupos sincronizados (16 o posterior). La compilación se ha probado con Xcode 27.2. Selecciona la instalación completa de Xcode como directorio de desarrollo.

Desde la raíz del repositorio ejecuta:

```sh
Tools/check mac
open Builds/DerivedData/Build/Products/Debug/ParallaxStudio.app
```

El monitor arranca con una escena sintética. Activa Point Cloud, elige Órbita 3D y arrastra sobre la imagen. Para probar la línea de tiempo abre una **copia** de [Orbit.parallax](Fixtures/Orbit.parallax) con Open. Save edit escribe el manifiesto de la sesión abierta.

### Probar las partículas sin cámara

```sh
Tools/check smoke
```

Este comando requiere Python 3 para generar una superficie sintética y prueba los siete efectos en Metal. En Studio elige **Escenario 3D → Abrir PLY** y abre `Builds/Demo.ply`. Selecciona Onda expansiva o Fractura de escaneo, mueve el cursor al inicio y pulsa Ver. La geometría permanece en metros. LiDAR puro colorea por distancia y LiDAR + RGB usa el color almacenado.

| Control | Acción |
| --- | --- |
| Clic en el monitor y WASD | Caminar |
| Q y E | Bajar y subir |
| Arrastrar | Girar la cámara |
| Vista exterior | Encuadrar la nube completa |
| Apuntar aquí | Fijar la referencia espacial del efecto |
| Foto PNG | Guardar el encuadre actual |
| Toma MP4 | Exportar el movimiento o el ciclo completo a 1080p30 sin audio |

El menú de cámara incluye dolly, travelling, grúa, arco y panorámica. Configura duración, recorrido e inversión. Caminar desde aquí conserva la pose actual. Las cámaras pueden atravesar superficies. El [catálogo de efectos](EFFECTS_CATALOG.md) explica el comportamiento y los parámetros.

## Capturar en iPhone

1. Abre [PARALLAX.xcworkspace](PARALLAX.xcworkspace) y selecciona ParallaxCapture. Configura tu equipo de firma y un identificador de aplicación disponible. Usa un iPhone con LiDAR trasero e iOS 17 o posterior.
2. Conecta el Mac y el teléfono a la misma red local de confianza. Selecciona iPhone en Source de Studio y autoriza el acceso a la red local. En Capture pulsa Escanear QR. Mantén el código de emparejamiento privado.
3. Con Simulation desactivada, elige Balanced y pulsa Start capture. Comprueba RGB, Depth y Validity en Studio. Revisa la resolución efectiva de profundidad antes de una sesión larga.
4. Pulsa REC en Studio. Mueve la cámara lentamente con solapamiento entre vistas. Pulsa STOP para cerrar la sesión. Conserva el directorio completo, incluidos el manifiesto y los registros binarios.

El [protocolo PLX](PROTOCOL.md) describe el enlace y sus límites. La [guía de validación](DEVICE_TESTING.md) cubre permisos, reconexión y diagnóstico.

## Dos rutas de edición

**Sesión y nodos.** En Open elige una carpeta `.parallax`. Usa In y Out para delimitar la secuencia. Nodes permite conectar ramas, mezclar entradas y deshacer cambios. Acumular In → Out crea una sala derivada a partir de 2 a 120 cuadros solapados. Export ofrece PNG, PLY y secuencias o MOV según la fuente.

**Reconstrucción completa experimental.** Requiere el motor Python local. En Apple Silicon se probó con macOS 27 y Python 3.14. La distribución binaria fijada de OpenCV requiere macOS 15 o posterior. Instala las dependencias dentro del proyecto:

```sh
python3.14 -m venv Builds/RoomEnv
Builds/RoomEnv/bin/python -m pip install --only-binary=:all: -r Tools/Room360/engine/requirements.txt
```

Abre una sesión RGB-D y pulsa **Escenario 3D → Reconstruir toma completa**. Elige un PLY nuevo. El motor procesa toda la sesión y abre el resultado. La aplicación busca el entorno y el script en la ruta del proyecto usada al compilar. Si mueves el proyecto, recrea el entorno y recompila. Para recorrer un PLY existente basta la aplicación de Mac.

El motor acepta entre 12 y 10 000 pares H.264 16:9 y profundidad Float32 LZFSE de 320 × 180, con intrínsecos, movimiento y desfase inferior a 35 ms. La fusión filtra distancias fuera de 0,32 a 4,5 m. Reserva varios GB temporales. La escena debe tener textura, solapamiento y pocos objetos móviles. La escala deriva de las mediciones de profundidad. La precisión absoluta no está certificada.

## Desarrollo y documentación

| Documento | Contenido |
| --- | --- |
| [Arquitectura](ARCHITECTURE.md) | Aplicaciones, paquete Swift, shaders y registro |
| [Sesiones](SESSION_FORMAT.md) | Formatos, compatibilidad y persistencia |
| [Herramientas](Tools/README.md) | Instalación, pruebas y utilidades de diagnóstico |
| [Rendimiento](PERFORMANCE.md) | Métricas y límites conocidos |
| [Decisiones técnicas](Documentation/ADR/) | Selección de tecnologías y diseño |
| [Hoja de ruta](ROADMAP.md) | Alcance actual y criterios pendientes |
| [Cambios](CHANGELOG.md) | Versión incluida |

El repositorio incluye únicamente muestras sintéticas. Guarda sesiones reales, exportaciones, claves y perfiles de firma fuera del control de versiones. Un PLY o HTML generado puede revelar geometría y colores del espacio capturado.
