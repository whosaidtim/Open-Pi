package de.whosaidtim.openpi

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import java.net.Inet4Address
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // --- mDNS: hält WLAN-Multicast für den Netzwerkscan offen ---
        MethodChannel(messenger, "de.whosaidtim.openpi/multicast")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        // Bewusst auf Hintergrund-Thread: Das Acquirieren des
                        // Locks kann über den Binder-Call zum WifiService auf
                        // manchen Geräten langsam sein und darf den
                        // Platform-Thread niemals blockieren (ANR-Gefahr).
                        Thread {
                            try {
                                val wifi =
                                    applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
                                if (multicastLock == null) {
                                    multicastLock =
                                        wifi.createMulticastLock("openpi-mdns").apply {
                                            setReferenceCounted(false)
                                            acquire()
                                        }
                                }
                            } catch (e: Exception) {
                                // ignorieren – mDNS geht ggf. auch ohne Lock
                            }
                        }.start()
                        result.success(true)
                    }
                    "release" -> {
                        multicastLock?.let { if (it.isHeld) it.release() }
                        result.success(true)
                    }
                    "localIpv4" -> {
                        // Bevorzugt WLAN/Ethernet (das Netz, in dem der Pi
                        // hängt) statt der allgemeinen Default-Route, die
                        // z. B. über Mobilfunk laufen kann. Kein
                        // Interface-Enum nötig und keine Location-Rechte.
                        try {
                            val cm =
                                getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
                            val preferred = cm.allNetworks.filter { network ->
                                val caps = cm.getNetworkCapabilities(network)
                                caps != null &&
                                    (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                                        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) &&
                                    !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                            }
                            val candidates =
                                preferred.ifEmpty { listOfNotNull(cm.activeNetwork) }
                            val ip = candidates.firstNotNullOfOrNull { network ->
                                cm.getLinkProperties(network)
                                    ?.linkAddresses
                                    ?.firstOrNull {
                                        it.address is Inet4Address &&
                                            !it.address.isLoopbackAddress
                                    }
                                    ?.address
                                    ?.hostAddress
                            }
                            result.success(ip)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // --- Lokale Alarme als Android-Benachrichtigungen ---
        MethodChannel(messenger, "de.whosaidtim.openpi/notifications")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> {
                        var granted = true
                        if (Build.VERSION.SDK_INT >= 33) {
                            granted =
                                checkSelfPermission(
                                    Manifest.permission.POST_NOTIFICATIONS
                                ) == PackageManager.PERMISSION_GRANTED
                            if (!granted) {
                                requestPermissions(
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    4711
                                )
                            }
                        }
                        result.success(granted)
                    }
                    "show" -> {
                        try {
                            val id = call.argument<Int>("id") ?: 1
                            val title = call.argument<String>("title") ?: "Open Pi"
                            val body = call.argument<String>("body") ?: ""
                            showNotification(id, title, body)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("show_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // --- Zugangsdaten verschlüsseln (Android-Keystore, AES-GCM) ---
        MethodChannel(messenger, "de.whosaidtim.openpi/crypto")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "encrypt" -> {
                        try {
                            val text = call.argument<String>("text") ?: ""
                            result.success(encryptText(text))
                        } catch (e: Exception) {
                            result.error("encrypt_failed", e.message, null)
                        }
                    }
                    "decrypt" -> {
                        try {
                            val blob = call.argument<String>("blob") ?: ""
                            result.success(decryptText(blob))
                        } catch (e: Exception) {
                            result.error("decrypt_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun getOrCreateSecretKey(): SecretKey {
        val alias = "openpi_secret_key"
        val keyStore = KeyStore.getInstance("AndroidKeyStore")
        keyStore.load(null)
        (keyStore.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator =
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    private fun encryptText(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
        val iv = cipher.iv
        val cipherBytes = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        val combined = ByteArray(iv.size + cipherBytes.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(cipherBytes, 0, combined, iv.size, cipherBytes.size)
        return Base64.encodeToString(combined, Base64.NO_WRAP)
    }

    private fun decryptText(blob: String): String {
        val combined = Base64.decode(blob, Base64.NO_WRAP)
        val iv = combined.copyOfRange(0, 12)
        val cipherBytes = combined.copyOfRange(12, combined.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            getOrCreateSecretKey(),
            GCMParameterSpec(128, iv)
        )
        return String(cipher.doFinal(cipherBytes), Charsets.UTF_8)
    }

    private fun showNotification(id: Int, title: String, body: String) {
        val channelId = "openpi_alerts"
        val manager =
            getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            val channel =
                NotificationChannel(
                    channelId,
                    "Grenzwert-Alarme",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description =
                        "Benachrichtigungen bei hoher CPU-Last, Speichernutzung oder Temperatur"
                }
            manager.createNotificationChannel(channel)
        }
        val launchIntent =
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
        val pendingIntent =
            PendingIntent.getActivity(
                this,
                id,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        @Suppress("DEPRECATION")
        val builder =
            if (Build.VERSION.SDK_INT >= 26) {
                Notification.Builder(this, channelId)
            } else {
                Notification.Builder(this)
            }
        val notification =
            builder
                .setSmallIcon(applicationInfo.icon)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setContentIntent(pendingIntent)
                .setAutoCancel(true)
                .setPriority(Notification.PRIORITY_HIGH)
                .build()
        manager.notify(id, notification)
    }

    override fun onDestroy() {
        multicastLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }
}
