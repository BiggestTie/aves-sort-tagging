package deckers.thibault.aves.channel.calls

import android.content.Context
import android.util.Log
import deckers.thibault.aves.BulkOperationService
import deckers.thibault.aves.utils.LogUtils
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler

// lets the app keep running in the background during bulk operations
class BulkOperationHandler(private val context: Context) : MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            val title = call.argument<String>("title")
            val done = call.argument<Int>("done") ?: 0
            val total = call.argument<Int>("total") ?: 0
            when (call.method) {
                "start" -> BulkOperationService.start(context, title, total)
                "update" -> BulkOperationService.update(context, title, done, total)
                "stop" -> BulkOperationService.stop(context)
                else -> {
                    result.notImplemented()
                    return
                }
            }
            result.success(null)
        } catch (e: Exception) {
            Log.w(LOG_TAG, "failed to handle bulk operation call=${call.method}", e)
            result.success(null)
        }
    }

    companion object {
        private val LOG_TAG = LogUtils.createTag<BulkOperationHandler>()
        const val CHANNEL = "deckers.thibault/aves/bulk_operation"
    }
}
