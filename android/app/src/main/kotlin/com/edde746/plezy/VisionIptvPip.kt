package com.edde746.plezy

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.TextureView
import android.widget.FrameLayout
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.PlaybackException
import androidx.media3.common.VideoSize
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Separate, muted Media3 instance. Never touches the main player's core or surface. */
@androidx.media3.common.util.UnstableApi
internal class VisionIptvPip(private val activity:Activity){
    private var player:ExoPlayer?=null
    private var overlay:FrameLayout?=null
    private var events:MethodChannel?=null
    private var border:android.view.View?=null
    private var corner=3
    private var focused=false
    private var moving=false
    private var focusColor=Color.WHITE
    private fun updateDecoration(){
        val frame=overlay?:return
        val root=frame.parent as? FrameLayout?:return
        val params=frame.layoutParams as FrameLayout.LayoutParams
        params.gravity=(if(corner%2==0)Gravity.LEFT else Gravity.RIGHT) or (if(corner<2)Gravity.TOP else Gravity.BOTTOM)
        val x=(root.width*0.025f).toInt();val y=(root.height*0.045f).toInt()
        params.setMargins(x,y,x,y);frame.layoutParams=params
        border?.background=GradientDrawable().apply{setColor(Color.TRANSPARENT);setStroke((activity.resources.displayMetrics.density*3).toInt().coerceAtLeast(2),if(focused||moving)focusColor else Color.WHITE)}
    }
    fun register(messenger:BinaryMessenger){
        events=MethodChannel(messenger,"com.plezy/vision_internal_pip")
        events?.setMethodCallHandler{call,result->
            try{
                when(call.method){
                    "open"->{
                        open(call.argument<String>("url").orEmpty(),call.argument<Boolean>("dash")==true,call.argument<String>("license"),call.argument<String>("licenseUrl"),call.argument<Int>("generation")?:0)
                        result.success(true)
                    }
                    "close"->{close();result.success(null)}
                    "visible"->{overlay?.visibility=if(call.argument<Boolean>("value")==true)android.view.View.VISIBLE else android.view.View.INVISIBLE;result.success(null)}
                    "audio"->{player?.volume=if(call.argument<Boolean>("enabled")==true)1f else 0f;result.success(null)}
                    "decoration"->{corner=(call.argument<Int>("corner")?:corner).coerceIn(0,3);focused=call.argument<Boolean>("focused")==true;moving=call.argument<Boolean>("moving")==true;focusColor=call.argument<Int>("focusColor")?:focusColor;updateDecoration();result.success(null)}
                    else->result.notImplemented()
                }
            }catch(e:Exception){close();result.error("PIP",e.javaClass.simpleName,null)}
        }
    }
    private fun open(url:String,dash:Boolean,license:String?,licenseUrl:String?,generation:Int){
        close()
        require(url.startsWith("http://")||url.startsWith("https://"))
        val root=activity.findViewById<FrameLayout>(android.R.id.content)
        val frame=FrameLayout(activity).apply{setBackgroundColor(Color.BLACK);isClickable=false;isFocusable=false}
        val texture=TextureView(activity)
        frame.addView(texture,FrameLayout.LayoutParams(-1,-1,Gravity.CENTER))
        val width=(root.width*0.30f).toInt().coerceAtLeast(160)
        val height=width*9/16
        val params=FrameLayout.LayoutParams(width,height,Gravity.BOTTOM or Gravity.RIGHT).apply{
            rightMargin=(root.width*0.025f).toInt();bottomMargin=(root.height*0.045f).toInt()
        }
        val outline=android.view.View(activity).apply{isClickable=false;isFocusable=false}
        frame.addView(outline,FrameLayout.LayoutParams(-1,-1));border=outline
        root.addView(frame,params);overlay=frame;updateDecoration()
        val p=ExoPlayer.Builder(activity).build()
        player=p
        p.volume=0f
        p.setVideoTextureView(texture)
        p.trackSelectionParameters=p.trackSelectionParameters.buildUpon().setMaxVideoSize(1280,720).setMaxVideoBitrate(3000000).setTrackTypeDisabled(C.TRACK_TYPE_TEXT,true).build()
        p.addListener(object:Player.Listener{
            override fun onRenderedFirstFrame(){if(player===p)events?.invokeMethod("ready",generation)}
            override fun onPlayerError(error:PlaybackException){if(player===p){close();events?.invokeMethod("failed",generation)}}
            override fun onVideoSizeChanged(videoSize:VideoSize){
                if(player!==p||videoSize.width<=0||videoSize.height<=0)return
                val aspect=videoSize.width*videoSize.pixelWidthHeightRatio/videoSize.height
                if(!aspect.isFinite()||aspect<=0)return
                val w=minOf(width,(height*aspect).toInt()).coerceAtLeast(1)
                val h=minOf(height,(width/aspect).toInt()).coerceAtLeast(1)
                texture.layoutParams=FrameLayout.LayoutParams(w,h,Gravity.CENTER)
            }
        })
        val item=MediaItem.Builder().setUri(url)
        if(dash)item.setMimeType(MimeTypes.APPLICATION_MPD)
        if(!license.isNullOrEmpty()||!licenseUrl.isNullOrEmpty()){
            val drm=MediaItem.DrmConfiguration.Builder(C.CLEARKEY_UUID)
            if(!licenseUrl.isNullOrEmpty())drm.setLicenseUri(licenseUrl)
            item.setDrmConfiguration(drm.build())
        }
        if(dash&&!license.isNullOrEmpty()){
            val manager=DefaultDrmSessionManager.Builder().setUuidAndExoMediaDrmProvider(C.CLEARKEY_UUID,FrameworkMediaDrm.DEFAULT_PROVIDER).build(LocalMediaDrmCallback(license.toByteArray(Charsets.UTF_8)))
            p.setMediaSource(DashMediaSource.Factory(DefaultDataSource.Factory(activity)).setDrmSessionManagerProvider{manager}.createMediaSource(item.build()))
        }else p.setMediaItem(item.build())
        p.prepare();p.playWhenReady=true
    }
    fun close(){
        val old=player;player=null
        try{old?.release()}catch(_:Exception){}
        overlay?.let{(it.parent as? android.view.ViewGroup)?.removeView(it)}
        overlay=null;border=null
    }
}
