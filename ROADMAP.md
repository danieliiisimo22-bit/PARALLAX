# Hoja de ruta

## Funcionalidad disponible

| Área | Alcance actual |
| --- | --- |
| Captura | Cámara RGB y profundidad sincronizada, movimiento, simulación y transmisión local con QR |
| Edición | Sesiones v1, salas v2, grafo ramificado, historial, marcas y exportación |
| Registro | Alineación nativa de intervalos cortos y reconstrucción experimental de una sesión completa |
| Visor | PLY en metros, color por distancia o RGB, navegación libre y cinco movimientos de cámara |
| Simulación | Dos deformaciones analíticas y cinco efectos con integración temporal en Metal |

## Prioridades de estabilización

1. **Distribución reproducible.** Empaquetar el motor de reconstrucción y comprobar que la aplicación firmada procesa una sesión en un Mac sin el árbol de fuentes.
2. **Precisión y cobertura.** Contrastar dimensiones conocidas en varios recintos. Registrar huecos, deriva y objetos duplicados. Rechazar una unión cuando falte evidencia de solapamiento.
3. **Continuidad de captura.** Medir sesiones de 20 minutos por perfil, percentiles de latencia, pares perdidos y reconexiones. Separar escritura y decodificación del hilo principal.
4. **Edición temporal.** Guardar poses y parámetros de simulación, interpolar fotogramas clave y exportar varios planos en una sola secuencia. Mantener compatibilidad con v1 y v2.
5. **Escenas dinámicas.** Separar geometría estática y elementos móviles antes de acumular trayectorias reales. Validar oclusiones con una secuencia de prueba repetible.

## Límites de esta versión

La reconstrucción conserva el componente conectado principal de una sesión. El visor completo trabaja sobre una nube estática. La simulación no calcula colisiones. Los cambios de cámara y partículas del visor no se guardan en el PLY. Las pruebas locales no garantizan una tasa de cuadros sostenida ni compatibilidad con todos los formatos de sensor.
