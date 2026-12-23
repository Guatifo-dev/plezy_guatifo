package com.edde746.plezy

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.KeyEvent
import android.os.Handler
import android.os.Looper
import android.view.TextureView
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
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

/** Independent Media3 surface for IPTV PiP; audio is muted until the viewer enables it. */
@androidx.media3.common.util.UnstableApi
internal class VisionIptvPip(private val activity:Activity){
    private var player:ExoPlayer?=null
    private var overlay:FrameLayout?=null
    private var videoFrame:FrameLayout?=null
    private var snapshotFrame:FrameLayout?=null
    private var snapshotBitmap:Bitmap?=null
    private var swapped=false
    private var swapBusy=false
    private var events:MethodChannel?=null
    private var border:android.view.View?=null
    private var corner=1
    private var focused=false
    private var moving=false
    // Keep the focused VOD PiP outline visibly distinct from its unfocused state.
    private var focusColor=Color.rgb(33,150,243)
    private var audioEnabled=false
    private var large=false
    private var currentGeneration=0
    private var controlsHint:TextView?=null
    private var videoTexture:TextureView?=null
    private var videoAspect=16f/9f
    private var showControlsHint=false
    private var originalCorner=1
    private var okDown=false
    private var okLong=false
    private val keyHandler=Handler(Looper.getMainLooper())
    private val okHold=Runnable{
        if(okDown&&focused&&!moving){
            okLong=true;moving=true;originalCorner=corner;updateDecoration()
        }
    }
    private fun updateDecoration(){
        val frame=overlay?:return
        val root=frame.parent as? FrameLayout?:return
        val params=frame.layoutParams as FrameLayout.LayoutParams
        val width=(root.width*(if(large)0.42f else 0.30f)).toInt().coerceAtLeast(160)
        params.width=width;params.height=width*9/16
        params.gravity=(if(corner%2==0)Gravity.LEFT else Gravity.RIGHT) or (if(corner<2)Gravity.TOP else Gravity.BOTTOM)
        val x=(root.width*0.025f).toInt();val y=(root.height*0.045f).toInt()
        params.setMargins(x,y,x,y);frame.layoutParams=params
        if(swapped){
            videoFrame?.layoutParams=FrameLayout.LayoutParams(-1,-1)
            val fullWidth=root.width.coerceAtLeast(1)
            val fullHeight=root.height.coerceAtLeast(1)
            val fitWidth=minOf(fullWidth,(fullHeight*videoAspect).toInt()).coerceAtLeast(1)
            val fitHeight=minOf(fullHeight,(fullWidth/videoAspect).toInt()).coerceAtLeast(1)
            videoTexture?.layoutParams=FrameLayout.LayoutParams(fitWidth,fitHeight,Gravity.CENTER)
        }else{
            val fitWidth=minOf(width,(params.height*videoAspect).toInt()).coerceAtLeast(1)
            val fitHeight=minOf(params.height,(width/videoAspect).toInt()).coerceAtLeast(1)
            videoTexture?.layoutParams=FrameLayout.LayoutParams(fitWidth,fitHeight,Gravity.CENTER)
        }
        border?.background=GradientDrawable().apply{setColor(Color.TRANSPARENT);setStroke((activity.resources.displayMetrics.density*3).toInt().coerceAtLeast(2),if(focused||moving)focusColor else Color.WHITE)}
        controlsHint?.visibility=if(showControlsHint&&moving)View.VISIBLE else View.GONE
    }
    private fun restoreIptvLayout(){
        val old=overlay
        old?.clearFocus()
        snapshotFrame?.let{(it.parent as? android.view.ViewGroup)?.removeView(it)}
        snapshotFrame=null
        val outline=border
        if(outline!=null&&(outline.parent as? android.view.ViewGroup)!==videoFrame){
            (outline.parent as? android.view.ViewGroup)?.removeView(outline)
            videoFrame?.addView(outline,FrameLayout.LayoutParams(-1,-1))
        }
        overlay=videoFrame
        videoFrame?.setOnKeyListener{_,keyCode,event->focused&&handleFocusedKey(keyCode,event)}
        swapped=false
        snapshotBitmap?.recycle();snapshotBitmap=null
        if(focused)enterFocus()
        updateDecoration()
    }
    private fun swapScreens(result:MethodChannel.Result){
        if(swapBusy){result.error("SWAP_BUSY","A screen swap is already running",null);return}
        if(swapped){
            audioEnabled=false;player?.volume=0f
            restoreIptvLayout()
            result.success(true)
            return
        }
        val root=activity.findViewById<FrameLayout>(android.R.id.content)
        val surface=root.findViewWithTag<SurfaceView>("plezy_mpv_video_surface")
        if(surface==null||surface.width<=0||surface.height<=0||!surface.holder.surface.isValid){
            result.error("NO_PLEX_FRAME","Plex video surface is not ready",null);return
        }
        swapBusy=true
        val bitmap=try{Bitmap.createBitmap(surface.width,surface.height,Bitmap.Config.ARGB_8888)}catch(e:Exception){
            swapBusy=false;result.error("CAPTURE_FAILED",e.message,null);return
        }
        PixelCopy.request(surface,bitmap,{copyResult->
            swapBusy=false
            if(copyResult!=PixelCopy.SUCCESS||overlay==null){
                bitmap.recycle()
                result.error("CAPTURE_FAILED","Could not capture the paused Plex frame ($copyResult)",null)
                return@request
            }
            val oldFrame=videoFrame?:run{bitmap.recycle();result.error("NO_IPTV_FRAME","IPTV surface is unavailable",null);return@request}
            val image=ImageView(activity).apply{
                setImageBitmap(bitmap);scaleType=ImageView.ScaleType.FIT_CENTER
                setBackgroundColor(Color.BLACK);isFocusable=false
            }
            val pipFrame=FrameLayout(activity).apply{setBackgroundColor(Color.BLACK);isClickable=true;isFocusable=true}
            pipFrame.addView(image,FrameLayout.LayoutParams(-1,-1,Gravity.CENTER))
            val outline=border
            if(outline!=null){
                (outline.parent as? android.view.ViewGroup)?.removeView(outline)
                pipFrame.addView(outline,FrameLayout.LayoutParams(-1,-1))
            }
            oldFrame.clearFocus()
            oldFrame.layoutParams=FrameLayout.LayoutParams(-1,-1)
            root.addView(pipFrame,FrameLayout.LayoutParams(160,90,Gravity.BOTTOM or Gravity.RIGHT))
            snapshotFrame=pipFrame;snapshotBitmap=bitmap;overlay=pipFrame;swapped=true
            pipFrame.setOnKeyListener{_,keyCode,event->focused&&handleFocusedKey(keyCode,event)}
            if(focused)enterFocus()
            updateDecoration()
            result.success(true)
        },Handler(Looper.getMainLooper()))
    }
    fun hasOverlay():Boolean = overlay != null
    fun supportsPlayerControls():Boolean = overlay != null && showControlsHint
    fun isFocused():Boolean = focused
    fun handleMenuShortcut():Boolean{
        if(overlay==null||!showControlsHint)return false
        if(focused)leaveFocus() else requestFocusWithAudio()
        return true
    }
    fun handleFocusShortcut():Boolean{
        if(overlay==null||!showControlsHint||focused)return false
        requestFocusWithAudio()
        return true
    }
    private fun requestFocusWithAudio(){
        val generation=currentGeneration
        events?.invokeMethod("focusRequested",generation,object:MethodChannel.Result{
            override fun success(result:Any?){
                if(result==true&&overlay!=null&&currentGeneration==generation){
                    enterFocus();audioEnabled=true;player?.volume=1f;updateDecoration()
                }
            }
            override fun error(code:String,message:String?,details:Any?){}
            override fun notImplemented(){}
        })
    }
    private fun enterFocus(){
        val frame=overlay?:return
        focused=true;frame.isFocusable=true;frame.isFocusableInTouchMode=true;frame.requestFocus();updateDecoration()
    }
    private fun leaveFocus(){
        keyHandler.removeCallbacks(okHold);okDown=false;okLong=false
        val hadAudio=audioEnabled
        audioEnabled=false;player?.volume=0f;focused=false
        if(swapped)restoreIptvLayout()
        val frame=overlay?:return
        if(hadAudio)events?.invokeMethod("audioChanged",mapOf("generation" to currentGeneration,"enabled" to false))
        frame.clearFocus();frame.isFocusable=false;frame.isFocusableInTouchMode=false
        updateDecoration();events?.invokeMethod("focusReleased",currentGeneration)
    }
    private fun saveCorner(){
        activity.getSharedPreferences("FlutterSharedPreferences",Activity.MODE_PRIVATE)
            .edit().putInt("flutter.vision_iptv_pip_corner",corner).apply()
    }
    private fun handleFocusedKey(keyCode:Int,event:KeyEvent):Boolean{
        val ok=keyCode==KeyEvent.KEYCODE_DPAD_CENTER||keyCode==KeyEvent.KEYCODE_ENTER||keyCode==KeyEvent.KEYCODE_NUMPAD_ENTER
        if(ok){
            if(event.action==KeyEvent.ACTION_DOWN){
                if(!okDown){
                    okDown=true;okLong=false
                    if(!moving)keyHandler.postDelayed(okHold,500L)
                }
                return true
            }
            if(event.action==KeyEvent.ACTION_UP){
                keyHandler.removeCallbacks(okHold)
                if(okDown){
                    val wasLong=okLong
                    okDown=false;okLong=false
                    if(moving&&!wasLong){moving=false;saveCorner();updateDecoration()}
                    else if(!wasLong)events?.invokeMethod("swapRequested",currentGeneration)
                }
                return true
            }
            return true
        }
        if(event.action!=KeyEvent.ACTION_DOWN&&event.action!=KeyEvent.ACTION_UP)return true
        if(keyCode==KeyEvent.KEYCODE_MENU){
            if(event.action==KeyEvent.ACTION_UP)leaveFocus()
            return true
        }
        if(keyCode==KeyEvent.KEYCODE_BACK||keyCode==KeyEvent.KEYCODE_ESCAPE){
            if(event.action==KeyEvent.ACTION_UP){
                if(moving){corner=originalCorner;moving=false;updateDecoration()}
                else events?.invokeMethod("closeRequested",currentGeneration)
            }
            return true
        }
        if(moving){
            if(event.action==KeyEvent.ACTION_DOWN&&event.repeatCount==0){
                when(keyCode){
                    KeyEvent.KEYCODE_DPAD_LEFT->corner=corner and 2
                    KeyEvent.KEYCODE_DPAD_RIGHT->corner=(corner and 2) or 1
                    KeyEvent.KEYCODE_DPAD_UP->corner=corner and 1
                    KeyEvent.KEYCODE_DPAD_DOWN->corner=(corner and 1) or 2
                }
                updateDecoration()
            }
            return true
        }
        when(keyCode){
            KeyEvent.KEYCODE_DPAD_LEFT,KeyEvent.KEYCODE_DPAD_RIGHT->{return true}
            KeyEvent.KEYCODE_DPAD_UP,KeyEvent.KEYCODE_DPAD_DOWN->{
                if(event.action==KeyEvent.ACTION_DOWN&&event.repeatCount==0)events?.invokeMethod("zapRequested",mapOf("generation" to currentGeneration,"delta" to if(keyCode==KeyEvent.KEYCODE_DPAD_UP)1 else -1))
                return true
            }
        }
        return false
    }
    fun register(messenger:BinaryMessenger){
        events=MethodChannel(messenger,"com.plezy/vision_internal_pip")
        events?.setMethodCallHandler{call,result->
            try{
                when(call.method){
                    "open"->{
                        open(call.argument<String>("url").orEmpty(),call.argument<Boolean>("dash")==true,call.argument<String>("license"),call.argument<String>("licenseUrl"),call.argument<Int>("generation")?:0,call.argument<Boolean>("showHint")==true)
                        result.success(true)
                    }
                    "switch"->{switchSource(call.argument<String>("url").orEmpty(),call.argument<Boolean>("dash")==true,call.argument<String>("license"),call.argument<String>("licenseUrl"),call.argument<Int>("generation")?:0);result.success(null)}
                    "close"->{close();result.success(null)}
                    "focus"->{requestFocusWithAudio();result.success(true)}
                    "unfocus"->{leaveFocus();result.success(null)}
                    "visible"->{
                        val visibility=if(call.argument<Boolean>("value")==true)View.VISIBLE else View.INVISIBLE
                        videoFrame?.visibility=visibility
                        snapshotFrame?.visibility=visibility
                        result.success(null)
                    }
                    "audio"->{audioEnabled=call.argument<Boolean>("enabled")==true;player?.volume=if(audioEnabled)1f else 0f;result.success(null)}
                    "swap"->{swapScreens(result)}
                    "decoration"->{corner=(call.argument<Int>("corner")?:corner).coerceIn(0,3);focused=call.argument<Boolean>("focused")==true;moving=call.argument<Boolean>("moving")==true;focusColor=call.argument<Int>("focusColor")?:focusColor;updateDecoration();result.success(null)}
                    else->result.notImplemented()
                }
            }catch(e:Exception){close();result.error("PIP",e.javaClass.simpleName,null)}
        }
    }
    private fun open(url:String,dash:Boolean,license:String?,licenseUrl:String?,generation:Int,showHint:Boolean){
        close()
        currentGeneration=generation;audioEnabled=false;large=false;focused=false;moving=false;showControlsHint=showHint
        require(url.startsWith("http://")||url.startsWith("https://"))
        val root=activity.findViewById<FrameLayout>(android.R.id.content)
        val frame=FrameLayout(activity).apply{setBackgroundColor(Color.BLACK);isClickable=true;isFocusable=false}
        val texture=TextureView(activity)
        videoTexture=texture
        frame.addView(texture,FrameLayout.LayoutParams(-1,-1,Gravity.CENTER))
        val width=(root.width*0.30f).toInt().coerceAtLeast(160)
        val height=width*9/16
        val params=FrameLayout.LayoutParams(width,height,Gravity.BOTTOM or Gravity.RIGHT).apply{
            rightMargin=(root.width*0.025f).toInt();bottomMargin=(root.height*0.045f).toInt()
        }
        val outline=android.view.View(activity).apply{isClickable=false;isFocusable=false}
        frame.addView(outline,FrameLayout.LayoutParams(-1,-1));border=outline
        if(showControlsHint){
            val hint=TextView(activity).apply{
                text="Flechas: mover PiP  ·  OK: confirmar  ·  Atrás: cancelar"
                setTextColor(Color.WHITE);textSize=15f;setBackgroundColor(0xDD000000.toInt())
                setPadding(16,8,16,8);visibility=View.GONE
            }
            controlsHint=hint
            root.addView(hint,FrameLayout.LayoutParams(-2,-2,Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply{
                topMargin=(12*activity.resources.displayMetrics.density).toInt()
            })
        }
        frame.setOnKeyListener{_,keyCode,event->focused&&handleFocusedKey(keyCode,event)}
        root.addView(frame,params);overlay=frame;videoFrame=frame;updateDecoration()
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
                videoAspect=aspect
                updateDecoration()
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
    private fun switchSource(url:String,dash:Boolean,license:String?,licenseUrl:String?,generation:Int){
        if(generation!=currentGeneration||player==null)return
        require(url.startsWith("http://")||url.startsWith("https://"))
        val p=player?:return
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
        p.volume=if(audioEnabled)1f else 0f
        p.prepare();p.playWhenReady=true
    }
    fun close(){
        keyHandler.removeCallbacks(okHold);okDown=false;okLong=false
        val old=player;player=null
        try{old?.release()}catch(_:Exception){}
        overlay?.let{(it.parent as? android.view.ViewGroup)?.removeView(it)}
        videoFrame?.let{if(it!==overlay)(it.parent as? android.view.ViewGroup)?.removeView(it)}
        snapshotFrame?.let{if(it!==overlay)(it.parent as? android.view.ViewGroup)?.removeView(it)}
        controlsHint?.let{(it.parent as? android.view.ViewGroup)?.removeView(it)}
        overlay=null;videoFrame=null;snapshotFrame=null;snapshotBitmap?.recycle();snapshotBitmap=null;swapped=false;swapBusy=false;border=null;controlsHint=null;videoTexture=null;focused=false;audioEnabled=false;large=false;moving=false;showControlsHint=false;videoAspect=16f/9f
    }
}
