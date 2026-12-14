# Arquitectura

El workspace incluye dos ejecutables y un paquete local Parallax. Los límites están en carpetas de Sources/Parallax. Un solo módulo simplifica el enlace y los recursos Metal. Las vistas de pantalla son específicas de plataforma.

| Componente | Responsabilidad |
| --- | --- |
| Apps/Capture | Cámara, sincronizador, movimiento y micrófono opcional en cola serie. Selección de destino y monitor móvil. |
| Core | Frame, Sound, Graph, Node, presets, color de acento y reproducción PCM. |
| Transport | Link con Network y Security, paquete, emulador reproducible y códecs. |
| Render y Shaders | Monitor MetalKit, Engine, escena, composición, geometría e historial. |
| Recording | Archive para fuentes y manifiesto, Geometry para PLY y Movie para exportación sin conexión. |
| Apps/Studio | Desk administra fuente, toma y tiempo. Console enlaza biblioteca, monitor, cadena e inspector. |

Cada frame real agrupa RGB comprimido, profundidad y sus metadatos. Los frames simulados llevan la receta temporal. El pase source materializa RGB y Z en RGBA16Float. Las muestras inválidas se representan con Z cero para pantalla. Los bytes originales permanecen separados. La proyección usa x = (u − cx) z / fx e y = (v − cy) z / fy, con parámetros normalizados. El eje Y apunta abajo y Z adelante. El muestreo por UV común supone encuadre coincidente. Falta calibrar distorsión y registro fino. Sin intrínsecos, la visualización usa una lente aproximada y se rechaza PLY de cámara.

El grafo admite de 1 a 8 nodos. Cada nodo puede leer la profundidad original. La cadena predeterminada alterna dos texturas. Routing.swift valida las conexiones personalizadas y ordena los antecesores de OUT. El motor procesa una vez cada nodo alcanzable y reserva una textura por salida activa para reutilizarla en ramas distintas. Un pase opcional mezcla el color procesado con la entrada secundaria. El vértice de cada punto reconstruye XYZ en metros y aplica una rotación alrededor de un pivote configurable sobre Z, con retroceso proporcional al giro. Proyecta con las intrínsecas y usa la Z de cámara transformada para resolver oclusiones. Planta es ortográfica en XZ. El apoyo RGB sin profundidad se restringe a Frontal. Una sola perspectiva deja huecos al descubrir superficies ocultas. La grabación se alimenta antes de los efectos. La exportación crea su propio motor.

Los shaders se cargan del bundle y se compilan al crear cada motor. Las cargas de red y captura están acotadas. La lectura de archivo, escritura de sesión y decodificación de monitor todavía pueden ocupar el hilo principal. Trasladarlas a trabajadores con contrapresión es una prioridad antes de tomas largas.

## Acumulación de intervalos cortos

Room.swift registra cada mapa contra una referencia mediante ICP proyectivo punto a plano, con pesos robustos y ecuaciones normales amortiguadas. Se supone movimiento pequeño entre cuadros consecutivos. La referencia avanza cuando el desplazamiento o el giro acumulado supera el umbral. Se detiene ante falta de solapamiento o error alto. La pose obtenida es una estimación local. Un plano uniforme no determina las seis componentes del movimiento. Véase la [guía de registro ICP de Open3D](https://www.open3d.org/html/tutorial/pipelines/icp_registration.html) sobre la función de error.

El primer cuadro aporta los puntos de referencia. Se incorporan puntos que proyectan fuera, sobre huecos o detrás de superficies anteriores, combinados en celdas de 12 mm con dos observaciones salvo intervalos de dos cuadros. Las zonas móviles pueden dejar restos. La cámara de recorrido opera en el espacio ajustado. Los colores de las salas se obtienen de luminancia almacenada y distancia. Las entradas de color del grafo no recolorean los puntos fusionados. Los primeros planos pueden ocultar huecos que reaparecen al girar. No hay cierre de bucle ni registro entre tomas distintas.

## Reconstrucción completa y cine

El flujo de sesión completa es independiente de Room.swift. CineSession inicia un proceso Python aislado en el entorno del proyecto. El motor extrae rasgos visuales, usa orientación inercial y profundidad para registrar vistas, refina superficies y conserva puntos con apoyo multivista. El PLY resultante alimenta CineRenderer. La sesión original permanece separada.

El renderizador proyecta posiciones métricas con prueba de profundidad. El anclaje de partículas se fija en el mundo. La simulación y la cámara se evalúan por separado para la previsualización y la exportación. El [registro de decisiones](Documentation/ADR/) describe los límites de cada ruta.
