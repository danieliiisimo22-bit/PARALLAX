# PLX 1

Studio activa el listener al elegir iPhone y lo cierra al cambiar de fuente. Bonjour anuncia _parallax._tcp en local. Puerto TCP 47192. NWParameters con acceptLocalOnly y sin interfaces celulares. Entrada manual IPv4 privada o link-local. Usar únicamente en LAN de confianza. No abrir puertos en el router.

TLS 1.2 PSK con suite 0x00A8 e identidad PLX1. Clave efímera aleatoria de 18 bytes en Base64, comunicada fuera del enlace. Una conexión activa. Cambiar de fuente y volver genera otra clave. No se persiste. No hay secreto hacia adelante con esta suite. Pendiente revisión independiente y migración a una identidad con autenticación mutua moderna.

| Bytes | Campo |
| --- | --- |
| 0–2 | ASCII PLX |
| 3 | Versión 1 |
| 4–7 | Longitud big endian del cuerpo, 1 a 16 000 000 |
| 8… | Property list binaria de Packet |

Packet lleva UUID de conexión, channel 0 probe, 1 reply o 2 frame, y sent en segundos de uptime. La respuesta conserva sent e incorpora arrival y replyTime del receptor. Con t1, t2, t3, t4 se estima offset remoto menos local como ((t2−t1)+(t3−t4))/2. TX → RX usa el reloj remoto corregido. Es una aproximación afectada por asimetría y planificación. El RTT incluye el trabajo de responder.

Frame usa sequence UInt64, time en segundos PTS, depthTime, scene, width, height, dw, dh, rgb H.264 AVCC con longitud NAL de cuatro bytes, sps y pps, depth Float32 LE en metros por filas con LZFSE, intrinsics [fx,fy,cx,cy] normalizados, orientation, device, profile, exposure, motion [aceleración xyz, velocidad angular xyz, cuaternión xyzw, tiempo] y audio opcional. La escena −1 indica cámara. Las escenas 0 a 2 usan secuencia, tiempo e identificador para generar el par. El canal frame multiplexa estos campos. No hay seis conexiones distintas.

Se aceptan dos envíos y dos entregas pendientes. Se descartan excedentes y se informa el contador local. Una sonda cada segundo detecta inactividad mayor a cinco segundos y el cliente vuelve a intentar a los dos segundos. El TCP puede retener datos en el sistema. Probar congestión real antes de comprometer latencias. Emulator modela FIFO acotada, pérdida, jitter, corte y caudal en pruebas.

## Extensiones compatibles de 0.3

Una invitación QR codifica PLX1, IPv4 y PSK Base64, separados por barras verticales. El escáner acepta IPv4 privada o link-local y 18 bytes de clave. La cámara sólo arranca al solicitarla. Tratar el QR como un secreto temporal. Evitar publicar pantallazos del QR activo. Se deshabilita reanudación TLS en las compilaciones actuales para exigir la clave vigente.

El enlace solicita clase interactiveVideo. Hay dos escrituras en curso, una espera que se reemplaza por el frame más nuevo y una barrera previa de dos tareas para limitar el almacenamiento. No se inicia un envío si la espera ya superó 50 ms. Las entregas pendientes a la interfaz siguen limitadas a dos. La sincronización de relojes selecciona la sonda de menor retardo neto entre las últimas ocho.

Una respuesta de reloj con acceptsPrediction habilita el predictor reversible entre pares compatibles. Con predictedDepth activo se rotan a la derecha 13 bits las palabras Float32 LE, se codifican diferencias modulares consecutivas desde cero, se aplica zigzag y se separan cuatro planos de bytes, menor primero. Se usa LZFSE y se elige la representación más corta. No hay dependencia de otros frames. Para receptores anteriores y archivos v1 se restaura el orden de bytes original y se comprime con LZFSE clásico.
