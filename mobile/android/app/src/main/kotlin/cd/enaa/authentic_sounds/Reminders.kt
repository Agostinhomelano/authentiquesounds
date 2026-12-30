package cd.enaa.authentic_sounds

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject

/**
 * Les rappels d'événements. L'application donne la liste ; le téléphone la garde et les affiche,
 * sans Internet et application fermée. Une seule alarme attend : celle du prochain rappel.
 */
object Reminders {
    const val ROUTE = "route"
    private const val CHANNEL = "cd.enaa.authentic_sounds.rappels"

    private fun store(context: Context) =
        context.getSharedPreferences("reminders", Context.MODE_PRIVATE)

    @Synchronized
    fun plan(context: Context, reminders: String) {
        // Android retarde un peu les alarmes : un rappel déjà dû s'affiche avant d'être remplacé.
        update(context)
        store(context).edit().putString("list", reminders).commit()
        update(context)
    }

    /** Affiche ce qui est dû, oublie ce qui est passé, et attend le suivant. */
    @Synchronized
    fun update(context: Context) {
        val now = System.currentTimeMillis()
        val all = JSONArray(store(context).getString("list", null) ?: "[]")
        val left = JSONArray()
        var next = Long.MAX_VALUE
        for (index in 0 until all.length()) {
            val reminder = all.getJSONObject(index)
            val at = reminder.getLong("at")
            if (at > now) {
                left.put(reminder)
                next = minOf(next, at)
            } else if (reminder.getLong("until") > now) {
                show(context, reminder)
            }
        }
        store(context).edit().putString("list", left.toString()).commit()
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val wake = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, ReminderReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        if (next == Long.MAX_VALUE) {
            alarms.cancel(wake)
        } else {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, wake)
        }
    }

    private fun show(context: Context, reminder: JSONObject) {
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    "Rappels d’événements",
                    NotificationManager.IMPORTANCE_HIGH,
                ),
            )
        }
        val route = reminder.getString("route")
        val open = Intent(context, MainActivity::class.java)
            // L'adresse distingue deux rappels affichés en même temps.
            .setData(Uri.parse("reminder:$route"))
            .putExtra(ROUTE, route)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val text = reminder.getString("text")
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(0xFF7A3B12.toInt())
            .setContentTitle(reminder.getString("title"))
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .setAutoCancel(true)
            .setContentIntent(
                PendingIntent.getActivity(
                    context,
                    0,
                    open,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
            .build()
        // « Aujourd'hui » prend la place de « Demain » pour le même événement.
        manager.notify(route, 1, notification)
    }
}

/** L'heure d'un rappel, un redémarrage du téléphone, une mise à jour ou un changement d'heure. */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Reminders.update(context)
}
