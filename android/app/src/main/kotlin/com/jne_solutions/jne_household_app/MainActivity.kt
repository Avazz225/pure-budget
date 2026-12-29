package com.jne_solutions.jne_household_app

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterFragmentActivity() {

    private val CHANNEL = "com.jne_solutions/uri"

    /** Category of a widget tap that is waiting for the first frame of the app. */
    private var pendingCategory: String? = null
    private var channel: MethodChannel? = null
    private var uiVisible = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // a recreated activity gets its old intent again
        if (savedInstanceState == null) handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        flutterEngine.renderer.addIsDisplayingFlutterUiListener(object : FlutterUiDisplayListener {
            override fun onFlutterUiDisplayed() {
                uiVisible = true
                deliver()
            }

            override fun onFlutterUiNoLongerDisplayed() {
                uiVisible = false
            }
        })
    }

    private fun handleIntent(intent: Intent) {
        val uri = intent.data ?: return
        if (uri.host != "addExpense") return
        pendingCategory = uri.getQueryParameter("categoryId") ?: return
        deliver()
    }

    private fun deliver() {
        val category = pendingCategory ?: return
        if (!uiVisible) return
        pendingCategory = null
        channel?.invokeMethod("addExpense", category)
    }
}
