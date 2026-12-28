package cd.enaa.authentic_sounds

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** Dit à l'application si le téléphone est en Wi-Fi, et l'espace qui lui reste. */
class DevicePlugin : FlutterPlugin, EventChannel.StreamHandler {
    private lateinit var context: Context
    private lateinit var space: MethodChannel
    private lateinit var network: EventChannel
    private var callback: ConnectivityManager.NetworkCallback? = null
    private val main = Handler(Looper.getMainLooper())

    private val connectivity
        get() = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        space = MethodChannel(binding.binaryMessenger, "authentic_sounds/space")
        space.setMethodCallHandler { call, result ->
            if (call.method == "free") {
                result.success(StatFs(context.filesDir.path).availableBytes)
            } else {
                result.notImplemented()
            }
        }
        network = EventChannel(binding.binaryMessenger, "authentic_sounds/network")
        network.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        space.setMethodCallHandler(null)
        network.setStreamHandler(null)
        onCancel(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        events.success(kind(connectivity.getNetworkCapabilities(connectivity.activeNetwork)))
        val listener = object : ConnectivityManager.NetworkCallback() {
            // Android appelle depuis un autre fil ; Flutter écoute sur le principal.
            private fun say(kind: String) {
                main.post { if (callback === this) events.success(kind) }
            }

            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) =
                say(kind(caps))

            override fun onLost(network: Network) = say("none")
        }
        callback = listener
        connectivity.registerDefaultNetworkCallback(listener)
    }

    override fun onCancel(arguments: Any?) {
        callback?.let { connectivity.unregisterNetworkCallback(it) }
        callback = null
    }

    private fun kind(caps: NetworkCapabilities?) = when {
        caps == null -> "none"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "wifi"
        else -> "mobile"
    }
}
