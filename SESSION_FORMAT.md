# Sesión .parallax v1

Directorio local. manifest.json contiene version, graph y markers basados en cero. Se escribe de manera atómica al crear, cerrar y guardar ediciones. frames.bin es una sucesión de registros independientes. Cada uno comienza con longitud UInt32 BE del cuerpo y tiempo Double IEEE 754 BE en segundos. Sigue el Frame de [PLX](PROTOCOL.md) en plist binaria. El lector construye índices de tiempos y posiciones en memoria, recorre cabeceras hasta la primera inválida o incompleta y carga el registro solicitado. No repara corrupción interna ni tiene checksum. El escritor sincroniza cada 30 números de secuencia y al cerrar.

La cámara conserva H.264 tal como se recibió, profundidad métrica sin pérdidas respecto al Float32 convertido, información disponible de captura y bloques mono Float32 LE con PTS y frecuencia. El vídeo de transporte ya es con pérdidas. La simulación guarda una receta dependiente del shader v1. Conservar la revisión de código al archivar trabajos sintéticos. Reservar versionado del generador antes de modificarlo.

Save edit reemplaza únicamente los ajustes y marcadores. El intervalo y los cambios por fotograma de parámetros no se guardan aún. Los renders se crean aparte. El MOV arranca en el primer PTS seleccionado, busca audio en los primeros diez frames e incluye AAC si lo encuentra. El final añade 1/30 s a la última marca. Las secuencias PNG no contienen audio. Los efectos temporales comienzan sin precalentamiento al exportar un intervalo.

El grafo 0.2 incorpora campos opcionales input, layer, mix y location en cada nodo y output en Graph. Sin ellos se usa el orden lineal original. Un lector 0.1 ignora los campos nuevos y no puede reproducir ni conservar las ramas al guardar. Para composiciones ramificadas usar Studio 0.2 o posterior.

En 0.4 el grafo admite fillRGB opcional, activo por defecto. Al leer una composición con efectos retirados se sustituye toda la cadena en memoria por Point Cloud frontal. Abrir una sesión conserva el archivo original. Save edit reemplaza el grafo del manifiesto. Para mantener la edición antigua usa Save JSON en otro archivo. La versión 0.3 de Studio queda disponible localmente para las composiciones antiguas.

0.5 añade campos opcionales al nodo. camera vale 0 para órbita, 1 para planta y 2 para frontal. elevation va de −1 a 1, pivot de 0,25 a 3 metros y zoom de 0,4 a 2. Un nodo sin camera usa órbita. La paleta 4 permite stops con tres vectores RGB normalizados en orden fondo, medio y cerca. Los presets 0.5 con paleta 4 requieren el visor actualizado. La geometría de las tomas originales permanece intacta.

## Salas derivadas v2

El manifiesto v2 indica que el archivo incluye una reconstrucción. Se guarda un Frame de referencia sin audio con room de hasta 400.000 registros Float32 little endian (X, Y, Z en metros y luminancia entre 0 y 1, 16 bytes por punto) y roomInfo descriptivo. Las aplicaciones v1 rechazan la versión. Las tomas v1 se siguen leyendo sin alterarlas. El nodo añade nearScale, midScale, farScale, lateral, advance, heightOffset y sweep opcionales. camera 3 selecciona Recorrido. El estado del grafo se guarda independientemente de los puntos métricos.

## Nubes de Escenario 3D

La salida completa es PLY binario little-endian con Y hacia arriba. Cada vértice ocupa 15 bytes, con X, Y y Z Float32 en metros y rojo, verde y azul UInt8 en ese orden. El visor nativo acepta hasta cinco millones de vértices y requiere la cabecera de este formato. El PLY no contiene la sesión, poses de cámara, pistas de edición ni el historial de simulación. Las exportaciones de cine son PNG o MP4 H.264 de 1920 × 1080 a 30 cuadros por segundo sin audio.
