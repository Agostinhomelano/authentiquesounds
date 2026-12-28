package cd.enaa.authentic_sounds

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

/** Partage le moteur de l'application avec le service de lecture. */
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Le moteur survit à la fenêtre : on n'ajoute la pièce qu'une fois.
        if (!flutterEngine.plugins.has(DevicePlugin::class.java)) {
            flutterEngine.plugins.add(DevicePlugin())
        }
    }
}
