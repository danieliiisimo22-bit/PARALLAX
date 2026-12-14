# Point Cloud · 0.6

Point Cloud es el nodo visual. Incluye el efecto opcional Barrido de luz. El tamaño y la paleta responden a la distancia. La luminancia de la entrada conserva detalles de los dedos y la cara. El brillo mínimo mantiene visibles las superficies oscuras.

- Órbita 3D usa solo muestras con Z válida. Arrastra sobre el monitor para cambiar el ángulo y la inclinación. Centro establece la distancia al eje de giro en metros. Usa 0,65 para un retrato y prueba entre 1 y 2 para una habitación. Centrar cámara devuelve la perspectiva original. Zoom ajusta el encuadre.
- Planta representa X y Z desde arriba. La cámara se encuentra abajo, al centro. Con zoom 1, una altura de pantalla equivale a 4,5 m.
- Frontal coincide con el encuadre de entrada. Solo esta vista admite RGB sin LiDAR.
- Personalizada tiene tres colores editables en Studio. Los colores se interpolan por distancia y se guardan en la sesión y el preset.
- Tamaño cambia el diámetro relativo al espaciado. Points ajusta el muestreo visual. Aumentarlo no añade mediciones al sensor.
- RGB sin LiDAR representa en azul los huecos sin profundidad. Son puntos 2D que se pueden ocultar y quedan fuera del PLY. Con la paleta Ember se distinguen mejor del resto.
- RGB, Depth y Validity permiten inspeccionar color, distancia y validez. En Validity el blanco indica profundidad positiva y finita.

Export → Comparación RGB-D · PNG compara dos nubes frontales de 10.000 puntos con y sin apoyo RGB. La sexta vista conserva el grafo y la densidad elegidos.

## Distancia y luz en el espacio

La distancia se divide en tres tramos consecutivos. Cerca multiplica los primeros 45 cm. Medio multiplica el recorrido entre 45 cm y 1 m. Fondo multiplica lo que excede de 1 m. Cada punto conserva su dirección desde el sensor y el orden de profundidad. Un punto a 2 m pasa a 1,23 m con Acercar fondo. El PLY conserva los metros registrados.

Barrido de luz ilumina una banda oblicua de puntos según su posición en la escena. Posición desplaza la banda. El recorrido exportado anima su posición. La vista Frontal reserva los píxeles sin profundidad para el diagnóstico y utiliza el primer cuadro de la sala.

## Escenario 3D · Partículas

Ráfaga desplaza los puntos en corrientes laterales con elevación y caída. Remolino gira los puntos hacia un eje vertical con altura y velocidad variables. Ambos conservan una fracción de la superficie original. El color del brillo se añade tras determinar el color de cada punto. LiDAR puro sigue sin consultar el RGB. Fuerza a cero o los extremos del ciclo preservan la nube. El control de flujo invierte la dirección y es independiente del sentido de la cámara.

## Simulación en Escenario 3D

Los cinco modos utilizan un centro fijo en metros. Los puntos fuera del radio se mantienen en reposo. Los movimientos de cámara se aplican después de la simulación.

| Modo | Movimiento | Ajuste para empezar |
|---|---|---|
| Onda expansiva | Pulso esférico que alcanza cada muestra según su distancia y provoca un rebote amortiguado | Radio 2,30 m, RGB |
| Fractura de escaneo | Las muestras se agrupan por altura y se separan con distintos retrasos y velocidades | Líneas de 0,032 m, LiDAR puro |
| Gravedad cero | Corrientes tridimensionales y empuje ascendente | Radio 1,25 m, fuerza 0,83 |
| Magnetismo | Atracción con componente tangencial | Radio 1,18 m, fuerza 1 |
| Eco de partículas | Dos posiciones filtradas siguen al punto desplazado | Radio 1,22 m, fuerza 0,93 |

Eco opera sobre la nube estática. El seguimiento temporal de personas requiere otra fuente y queda pendiente. Ráfaga y Remolino mantienen su comportamiento anterior.
