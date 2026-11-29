// Picks the right MQTT transport for the platform:
//  - Android / iOS / Windows / macOS: raw TCP (Mosquitto 1883) or TLS (AWS 8883)
//  - Flutter Web (Chrome): MQTT over WebSockets (Mosquitto 9001), because
//    browsers cannot open raw TCP sockets.
export 'mqtt_client_factory_io.dart'
    if (dart.library.js_interop) 'mqtt_client_factory_web.dart';
