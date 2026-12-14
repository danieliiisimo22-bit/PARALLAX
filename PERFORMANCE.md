# Rendimiento y medición

Distingue la tasa del sensor, los pares enviados, los pares recibidos y las imágenes presentadas. La latencia estimada entre dos relojes no incluye necesariamente exposición, codificación, decodificación y presentación.

## Protocolo

1. Registra modelo de hardware, memoria, versiones, modo de compilación, resolución y densidad de puntos.
2. Ejecuta `swift test --filter MetalTests` y separa el tiempo de GPU del coste total de la aplicación. Mantén idéntico el encuadre al comparar perfiles.
3. Para red, mide pares ausentes por secuencia, RTT y percentiles de entrega. Para latencia extremo a extremo filma un estímulo y la pantalla con un reloj común.
4. Para cine, compara reproducción hacia delante, cambio de parámetros, salto hacia atrás y exportación del mismo intervalo. Verifica duración y número de cuadros del vídeo final.

## Costes relevantes

El lector de sesiones genera el índice en memoria. El registro completo mantiene datos temporales en disco y utiliza CPU para rasgos y optimización. La simulación de partículas reserva 64 bytes por punto además de la nube y las texturas. Retroceder puede requerir repetir pasos. El objetivo de exportación de 30 fps describe el archivo y no garantiza tiempo real en el visor.
