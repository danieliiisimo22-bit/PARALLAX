# Validación en dispositivo

## Preparación

Configura el equipo de firma en Xcode, comprueba el permiso de cámara y habilita el acceso a la red local en ambos equipos. El movimiento es necesario para el registro completo. El micrófono es opcional. Cierra otros receptores que utilicen TCP 47192.

## Secuencia de validación

1. Conecta Capture y Studio mediante QR. Con Simulation activada verifica recepción de cuadros y actualización del reloj. Detén la captura antes de volver a escanear.
2. Desactiva Simulation y prueba Balanced. Evalúa un plano texturado, objetos a distintas distancias y una oclusión móvil. Compara RGB, Depth y Validity. Un píxel sin Z debe permanecer inválido en la geometría.
3. Graba 30 segundos con movimiento lento y solapamiento. Detén la sesión, abre una copia, busca un fotograma intermedio y exporta un PNG y una nube. Confirma que editar los marcadores no cambia frames.bin.
4. Reconstruye la sesión si el perfil de profundidad es compatible. Contrasta distancias conocidas y revisa los huecos desde dos perspectivas. Prueba el ciclo completo de un efecto y la navegación manual.
5. Interrumpe la conexión durante una prueba separada y mide la recuperación. Comprueba el rechazo de una clave incorrecta. Al renovar la invitación descarta el QR anterior.
6. Repite con cada perfil durante al menos 20 minutos. Registra tasas de entrega, temperatura, memoria y deriva de reloj. Compara cada prueba con una referencia bajo condiciones equivalentes.

## Diagnóstico

| Síntoma | Comprobación |
| --- | --- |
| El QR no conecta | Revisa permisos, dirección IPv4, aislamiento de clientes y vigencia de la invitación |
| Hay color pero falta profundidad | Verifica cámara LiDAR trasera, perfil seleccionado y sincronización |
| Se rechaza la reconstrucción | Comprueba dimensiones efectivas, intrínsecos, IMU, solapamiento y espacio temporal |
| La nube queda fuera de cámara | Selecciona Vista exterior y revisa escala y orientación Y |
| La prueba de enlace agota el tiempo | Cierra otros receptores, verifica el puerto y repite sin carga adicional |
