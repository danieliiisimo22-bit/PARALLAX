# Validación de la distribución

Entorno de referencia en Apple Silicon M1, macOS 27, Xcode 27 y Python 3.14. Las comprobaciones de compilación de iOS se ejecutan sin firma. Las pruebas de integración con grabaciones requieren copias locales separadas del código.

La muestra Orbit permite comprobar la lectura de sesiones antiguas. El generador de geometría genera una superficie RGB sin imágenes de cámara. El ensayo del visor comprueba que invertir el color no altera la visualización por distancia, que los ajustes afectan al render y que los efectos vuelven a la geometría inicial.

La prueba de reconexión local puede agotar su plazo de diez segundos bajo carga. Registrar cualquier fallo antes de repetir. Los criterios de validación sostenida se describen en [Rendimiento](PERFORMANCE.md).
