package com.guatifo.plezyremote

import android.content.Context
import android.net.Uri
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import android.view.Gravity
import android.graphics.Color
import androidx.media3.common.MediaItem
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.PlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.BinaryMessenger
import org.json.JSONObject
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec
import javax.crypto.spec.GCMParameterSpec
import android.util.Base64

class RemotePlayerFactory(messenger:BinaryMessenger):PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    private val ui=MethodChannel(messenger,"plezyvision.remote/player_ui")
    override fun create(context:Context,viewId:Int,args:Any?):PlatformView =
        RemotePlayer(context,args as? Map<*,*> ?: emptyMap<String,Any>(),ui)
}
private class RemotePlayer(context:Context,args:Map<*,*>,private val ui:MethodChannel):PlatformView {
    private val root=FrameLayout(context).apply{setBackgroundColor(Color.BLACK);keepScreenOn=true}
    private val view=PlayerView(context)
    private val error=TextView(context).apply{
        setTextColor(Color.WHITE);gravity=Gravity.CENTER;setBackgroundColor(Color.BLACK);visibility=View.GONE
    }
    private var player:ExoPlayer?=null
    private val lease=args["lease"] as? String ?: ""
    private var disposed=false
    private fun report(event:String){if(!disposed)ui.invokeMethod(event,mapOf("lease" to lease))}
    init {
        root.addView(view,FrameLayout.LayoutParams(-1,-1))
        root.addView(error,FrameLayout.LayoutParams(-1,-1))
        try {
            val secret=args["secret"] as String
            val key=MessageDigest.getInstance("SHA-256").digest(("vision-playback-v1:"+secret).toByteArray(Charsets.UTF_8))
            val cipher=Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE,SecretKeySpec(key,"AES"),GCMParameterSpec(128,Base64.decode(args["iv"] as String,Base64.DEFAULT)))
            cipher.updateAAD(lease.toByteArray(Charsets.UTF_8))
            val data=JSONObject(String(cipher.doFinal(Base64.decode(args["encrypted"] as String,Base64.DEFAULT)),Charsets.UTF_8))
            val url=data.getString("url")
            val uri=Uri.parse(url)
            require(uri.scheme in listOf("http","https"))
            val item=MediaItem.Builder().setUri(uri)
            when(data.optString("manifest").lowercase()){
                "hls","m3u8"->item.setMimeType(MimeTypes.APPLICATION_M3U8)
                "dash","mpd"->item.setMimeType(MimeTypes.APPLICATION_MPD)
            }
            val drm=data.optString("drm").lowercase(java.util.Locale.ROOT)
            val license=data.optString("licenseUrl")
            val localLicense=data.optString("localLicense")
            val localClearKey=drm in listOf("clearkey","org.w3.clearkey")&&localLicense.isNotEmpty()
            if(drm.isNotEmpty()){
                val uuid=when(drm){
                    "clearkey","org.w3.clearkey"->C.CLEARKEY_UUID
                    "widevine","com.widevine.alpha"->C.WIDEVINE_UUID
                    else->throw IllegalArgumentException("Unsupported DRM")
                }
                require(localClearKey||license.isNotEmpty())
                val configuration=MediaItem.DrmConfiguration.Builder(uuid)
                if(!localClearKey)configuration.setLicenseUri(license)
                item.setDrmConfiguration(configuration.build())
                if(drm in listOf("clearkey","org.w3.clearkey"))item.setMimeType(MimeTypes.APPLICATION_MPD)
            }
            val builder=ExoPlayer.Builder(context)
            if(localClearKey){
                val manager=DefaultDrmSessionManager.Builder()
                    .setUuidAndExoMediaDrmProvider(C.CLEARKEY_UUID,FrameworkMediaDrm.DEFAULT_PROVIDER)
                    .build(LocalMediaDrmCallback(localLicense.toByteArray(Charsets.UTF_8)))
                builder.setMediaSourceFactory(DefaultMediaSourceFactory(context).setDrmSessionManagerProvider{manager})
            }
            val exo=builder.build()
            player=exo
            view.player=exo
            view.useController=true
            view.controllerShowTimeoutMs=3000
            view.setControllerVisibilityListener(PlayerView.ControllerVisibilityListener { visibility ->
                ui.invokeMethod("controls",mapOf("lease" to lease,"visible" to (visibility==View.VISIBLE)))
            })
            view.showController()
            exo.addListener(object:Player.Listener{
                override fun onPlaybackStateChanged(state:Int){
                    when(state){
                        Player.STATE_BUFFERING->report("buffering")
                        Player.STATE_READY->report("ready")
                        Player.STATE_ENDED->report("failed")
                    }
                }
                override fun onPlayerError(e:PlaybackException){
                    report("failed")
                    exo.stop()
                    error.text="No se pudo reproducir el canal ("+e.errorCodeName+"). Vuelve atrás o cambia de canal."
                    error.visibility=View.VISIBLE
                }
            })
            exo.setMediaItem(item.build())
            exo.prepare()
            exo.playWhenReady=true
        } catch(e:Exception) {
            player?.release();player=null
            report("failed")
            error.text="No se pudo iniciar el reproductor"
            error.visibility=View.VISIBLE
        }
    }
    override fun getView():View=root
    override fun dispose(){disposed=true;view.player=null;player?.release();player=null;root.keepScreenOn=false}
}
