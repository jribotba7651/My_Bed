# Estado del proyecto: Mi Cama

Actualizado: 2026-12-28

App de iPhone + servicio en la Mac mini para una cama Reverie. **Todavía no se ha probado con la cama real.**

## Qué hace

- **Control:** la cama vista de lado sobre un arco de 180°. Se arrastran cabeza y pies, o se ajustan punto por punto.
- **Noche:** posición inicial, a qué hora empieza a bajar y a qué hora debe estar plana. La ejecuta la Mac mini.
- **Masaje, Horarios, Ajustes:** como antes. Los horarios ahora sí llegan a la Mac mini.

## Primera prueba con la cama

1. Cierra la app original de Reverie en todos los teléfonos.
2. `./scripts/open-ios.sh`, escoge tu Team y corre la app en el iPhone.
3. En Control, toca **Buscar**. Debe ponerse verde.
4. Toca **Flat**. Si la cama responde, el protocolo es el correcto.
5. Sube la cabeza a 20 y baja con el botón **-** un punto a la vez. ¿Se mueve con un solo punto? ¿Cuánto ruido hace?
6. En Ajustes, mira "Posición que informa la cama". Si dice números, la app sabe dónde está de verdad.
7. En la Mac mini: `./scripts/start-bridge.sh`, y conecta la app con la dirección y clave que imprime.
8. En Noche, haz una bajada corta de 20 a 30 minutos despierto antes de dejarla toda la noche.

## Lo que falta saber

- Si la cama entiende este protocolo (hay modelos Reverie sin Bluetooth o con otro).
- Si respeta pasos de un punto.
- Si informa su posición.
- Si la Mac mini alcanza la cama desde donde está.

Protocolo: [smartbed-mqtt](https://github.com/richardhopton/smartbed-mqtt). Detalles del servicio en `bridge/README.md`.
