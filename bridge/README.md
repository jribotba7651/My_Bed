# Servicio de la Mac mini

Le habla a la cama por el Bluetooth de la propia Mac y la baja poco a poco durante la noche, aunque el iPhone esté dormido. No hace falta el ESP32 (sigue disponible con `TRANSPORT=esp32`).

## Arrancar

```bash
./scripts/start-bridge.sh          # cama real
./scripts/start-bridge.sh --mock   # cama simulada
```

Córrelo desde **Terminal**, en la Mac, no por SSH: macOS pide el permiso de Bluetooth a nombre de Terminal. Al arrancar imprime la dirección y la clave para la app.

## Cómo baja

- A la hora de empezar pone la cama en la posición escogida (opcional) y desde ahí solo baja.
- Un punto (de 100) a la vez cuando el tiempo alcanza, con al menos 10 minutos entre movimientos para no arrancar tanto el motor.
- Nunca baja más de 5 puntos en un movimiento, ni siquiera para recuperar tiempo perdido.
- Si no alcanza la cama, reintenta. Si pasa una hora de la hora final, la deja como está.
- Si la Mac se reinicia y vuelves a correr el programa, sigue donde iba.
- Cualquier preset, memoria o "Parar" desde la app cancela la bajada de esa noche.

**Límite:** respetar los cambios hechos con el control remoto depende de que la cama informe su posición. Si no la informa, el siguiente pasito la lleva a donde iba el plan, que puede ser más arriba. Con el control remoto, para primero la bajada en la app.

## API

Todo requiere `Authorization: Bearer <API_TOKEN>`.

| Método | Path | |
|---|---|---|
| GET | `/health` | |
| GET | `/position` | posición que informa la cama, o `null` |
| POST | `/command` | un comando inmediato |
| GET / PUT | `/ramp` | ver o guardar la bajada nocturna |
| POST | `/ramp/start`, `/ramp/stop` | empezar ahora, parar |
| GET / PUT / POST / DELETE | `/schedules` | horarios de un solo comando |

## Pruebas

```bash
npm test
```
