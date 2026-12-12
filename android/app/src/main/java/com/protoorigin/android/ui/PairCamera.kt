package com.protoorigin.android

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Bitmap
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.*
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter
import java.util.concurrent.Executors

@Composable
fun PairCode(code: String) {
    val bitmap = remember(code) {
        val qr = QRCodeWriter().encode(code, BarcodeFormat.QR_CODE, 768, 768)
        val pixels = IntArray(qr.width * qr.height) { if (qr[it % qr.width, it / qr.width]) -16777216 else -1 }
        Bitmap.createBitmap(pixels, qr.width, qr.height, Bitmap.Config.ARGB_8888).asImageBitmap()
    }
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Image(bitmap, "本机接入码", Modifier.size(264.dp))
    }
}

@Composable
fun PairScanner(scanned: (String) -> Unit, failure: (String) -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current
    var granted by remember { mutableStateOf(context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it) granted = true else failure("相机权限未开启，可手动粘贴接入码")
    }
    if (!granted) {
        LaunchedEffect(Unit) { launcher.launch(Manifest.permission.CAMERA) }
        return
    }
    val view = remember { PreviewView(context).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE } }
    AndroidView({ view }, Modifier.fillMaxWidth().height(300.dp))
    DisposableEffect(lifecycle) {
        val future = ProcessCameraProvider.getInstance(context)
        val worker = Executors.newSingleThreadExecutor()
        val preview = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
        val analysis = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
        var provider: ProcessCameraProvider? = null
        var closed = false
        future.addListener({
            if (!closed) {
                try {
                    val camera = future.get()
                    provider = camera
                    val reader = QRCodeReader()
                    analysis.setAnalyzer(worker) { frame ->
                        try {
                            // 只传递亮度平面，行末可能有填充，最后一行不保证完整 stride。
                            val plane = frame.planes[0]
                            val bytes = ByteArray(plane.rowStride * frame.height)
                            plane.buffer.get(bytes, 0, minOf(bytes.size, plane.buffer.remaining()))
                            val source = PlanarYUVLuminanceSource(bytes, plane.rowStride, frame.height,
                                0, 0, frame.width, frame.height, false)
                            val code = reader.decode(BinaryBitmap(HybridBinarizer(source))).text
                            context.mainExecutor.execute { if (!closed) scanned(code) }
                        } catch (_: ReaderException) {
                            // 未完整捕捉二维码，继续识别下一帧。
                        } finally { frame.close() }
                    }
                    camera.bindToLifecycle(lifecycle, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
                } catch (_: Exception) { failure("无法启动相机，可手动粘贴接入码") }
            }
        }, context.mainExecutor)
        onDispose {
            closed = true
            analysis.clearAnalyzer()
            provider?.unbind(preview, analysis)
            worker.shutdown()
        }
    }
}
