package cd.enaa.authentic_sounds

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.MediaStore
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/** Dit à l'application si le téléphone est en Wi-Fi, l'espace qui lui reste, dessine les PDF et installe les mises à jour. */
class DevicePlugin : FlutterPlugin, EventChannel.StreamHandler {
    private lateinit var context: Context
    private lateinit var space: MethodChannel
    private lateinit var pdf: MethodChannel
    private lateinit var app: MethodChannel
    private lateinit var network: EventChannel
    private val painter = Executors.newSingleThreadExecutor()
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
        pdf = MethodChannel(binding.binaryMessenger, "authentic_sounds/pdf")
        pdf.setMethodCallHandler { call, result ->
            // Dessiner une page prend du temps : jamais sur le fil de l'écran.
            painter.execute {
                val answer = runCatching {
                    when (call.method) {
                        "pages" -> open(call.argument("path")!!) { it.pageCount }
                        "picture" -> open(call.argument("path")!!) {
                            draw(it, call.argument("page")!!, call.argument("width")!!)
                        }
                        "save" -> save(
                            File(call.argument<String>("path")!!),
                            call.argument("name")!!,
                            call.argument("mime")!!,
                        )
                        else -> null
                    }
                }
                main.post {
                    answer.fold(
                        { if (it == null) result.notImplemented() else result.success(it) },
                        { result.error("pdf", it.message, null) },
                    )
                }
            }
        }
        app = MethodChannel(binding.binaryMessenger, "authentic_sounds/app")
        app.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "version" -> result.success(version())
                    "install" -> {
                        install(call.argument("path")!!)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("app", error.message, null)
            }
        }
        network = EventChannel(binding.binaryMessenger, "authentic_sounds/network")
        network.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        space.setMethodCallHandler(null)
        pdf.setMethodCallHandler(null)
        app.setMethodCallHandler(null)
        network.setStreamHandler(null)
        onCancel(null)
    }

    private fun version(): Map<String, Any?> {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return mapOf(
            "name" to info.versionName,
            "build" to PackageInfoCompat.getLongVersionCode(info),
        )
    }

    /** Ouvre l'installateur d'Android. Lui seul installe, et refuse une autre signature. */
    private fun install(path: String) {
        val file = FileProvider.getUriForFile(context, "${context.packageName}.updates", File(path))
        context.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(file, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }

    /**
     * Copie un fichier dans les Téléchargements du téléphone. Rend faux sur un Android d'avant
     * 2019 : il faudrait un droit sur tous les fichiers, on ouvre plutôt le partage.
     */
    private fun save(file: File, name: String, mime: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            share(file, name, mime)
            return false
        }
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val place = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)!!
        try {
            resolver.openOutputStream(place)!!.use { out -> file.inputStream().use { it.copyTo(out) } }
            // Visible seulement une fois entier.
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(place, values, null, null)
        } catch (error: Exception) {
            resolver.delete(place, null, null)
            throw error
        }
        return true
    }

    private fun share(file: File, name: String, mime: String) {
        val copy = File(File(context.cacheDir, "shared").apply { mkdirs() }, name)
        file.copyTo(copy, overwrite = true)
        val address = FileProvider.getUriForFile(context, "${context.packageName}.updates", copy)
        val send = Intent(Intent.ACTION_SEND)
            .setType(mime)
            .putExtra(Intent.EXTRA_STREAM, address)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(
            Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }

    private fun <T> open(path: String, use: (PdfRenderer) -> T): T =
        ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { file ->
            PdfRenderer(file).use(use)
        }

    private fun draw(pdf: PdfRenderer, index: Int, width: Int): ByteArray =
        pdf.openPage(index).use { page ->
            // Une page très longue reste dans une taille que le téléphone supporte.
            val height = (width.toLong() * page.height / page.width).coerceIn(1, 4096).toInt()
            val picture = Bitmap.createBitmap(
                (height.toLong() * page.width / page.height).coerceIn(1, 4096).toInt(),
                height,
                Bitmap.Config.ARGB_8888,
            )
            picture.eraseColor(Color.WHITE) // un PDF n'a pas de fond
            page.render(picture, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            val out = ByteArrayOutputStream()
            picture.compress(Bitmap.CompressFormat.JPEG, 90, out)
            picture.recycle()
            out.toByteArray()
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
