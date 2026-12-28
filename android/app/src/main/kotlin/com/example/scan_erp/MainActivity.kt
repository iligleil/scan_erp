package com.example.scan_erp

import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PersistableBundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

class MainActivity: FlutterActivity(), EventChannel.StreamHandler {
    private val clipboardChannel = "scan_erp/clipboard_stream"
    private val batteryChannel = "scan_erp/battery_stream"

    private var clipboardManager: ClipboardManager? = null
    private var clipboardEvents: EventChannel.EventSink? = null
    private var batteryEvents: EventChannel.EventSink? = null
    private var batteryReceiver: BroadcastReceiver? = null

    private val clipboardListener = ClipboardManager.OnPrimaryClipChangedListener {
        val manager = clipboardManager ?: return@OnPrimaryClipChangedListener
        val item = manager.primaryClip?.getItemAt(0) ?: return@OnPrimaryClipChangedListener
        val text = item.coerceToText(this).toString().trim()

        if (text.isEmpty()) return@OnPrimaryClipChangedListener

        clipboardEvents?.success(text)
        clearClipboardSilently(manager)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, clipboardChannel)
            .setStreamHandler(this)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, batteryChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    eventSink: EventChannel.EventSink?
                ) {
                    batteryEvents = eventSink
                    val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)

                    // The sticky broadcast provides the current level immediately.
                    val stickyIntent = registerReceiver(null, filter)
                    sendBatteryLevel(stickyIntent)

                    val receiver = object : BroadcastReceiver() {
                        override fun onReceive(context: Context?, intent: Intent?) {
                            sendBatteryLevel(intent)
                        }
                    }
                    batteryReceiver = receiver

                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
                    } else {
                        @Suppress("DEPRECATION")
                        registerReceiver(receiver, filter)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    batteryReceiver?.let { unregisterReceiver(it) }
                    batteryReceiver = null
                    batteryEvents = null
                }
            })
    }

    override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink?) {
        clipboardEvents = eventSink
        clipboardManager = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        clipboardManager?.addPrimaryClipChangedListener(clipboardListener)
    }

    override fun onCancel(arguments: Any?) {
        clipboardManager?.removePrimaryClipChangedListener(clipboardListener)
        clipboardManager = null
        clipboardEvents = null
    }

    private fun sendBatteryLevel(intent: Intent?) {
        if (intent == null) return

        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level >= 0 && scale > 0) {
            batteryEvents?.success((level * 100) / scale)
        }
    }

    private fun clearClipboardSilently(manager: ClipboardManager) {
        val clip = ClipData.newPlainText("", "")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            clip.description.extras = PersistableBundle().apply {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
        }

        manager.setPrimaryClip(clip)
    }
}