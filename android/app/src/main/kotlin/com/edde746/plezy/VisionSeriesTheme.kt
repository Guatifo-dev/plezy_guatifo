package com.edde746.plezy
import android.media.MediaPlayer
import android.media.AudioAttributes
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal object VisionSeriesTheme {
    private val handler=Handler(Looper.getMainLooper())
    private var player:MediaPlayer?=null
    private var key:String?=null
    private var ready=false
    private var paused=true
    private var volume=0.3f
    private var level=0f
    private var generation=0
    private var fadingOut=false
    private var looping=true
    private var channel:MethodChannel?=null
    private val endWatch=object:Runnable{override fun run(){
        val p=player?:return
        if(!ready||looping||paused)return
        try{if(p.isPlaying&&p.duration-p.currentPosition<=800&&!fadingOut){fadingOut=true;fade(0f){fadingOut=false};return}}catch(_:Exception){}
        handler.postDelayed(this,80)
    }}
    private val waiters=mutableListOf<MethodChannel.Result>()
    fun register(messenger:BinaryMessenger){
        channel=MethodChannel(messenger,"com.guatifo.plezy/series_theme")
        channel!!.setMethodCallHandler{call,result->
            try{
                when(call.method){
                    "open" -> {open(call.argument<String>("key")!!,call.argument<String>("url")!!,(call.argument<Double>("volume")?:0.3).toFloat().coerceIn(0f,1f),call.argument<Boolean>("paused")?:false,call.argument<Boolean>("loop")?:true);result.success(null)}
                    "restart" -> {restart();result.success(null)}
                    "loop" -> {looping=true;player?.let{if(ready)it.isLooping=true};if(paused)restart();result.success(null)}
                    "pause" -> {pause(result)}
                    "resume" -> {resume();result.success(null)}
                    "fadeStop" -> {fadeStop();result.success(null)}
                    "stop" -> {stop();result.success(null)}
                    else -> result.notImplemented()
                }
            }catch(_:Exception){stop();result.error("THEME","Música no disponible",null)}
        }
    }
    private fun finishWaiters(){val list=waiters.toList();waiters.clear();list.forEach{it.success(null)}}
    private fun open(id:String,url:String,target:Float,hold:Boolean,loop:Boolean){
        if(key==id&&player!=null){volume=target;if(hold)pause(null) else resume();return}
        stop()
        key=id;paused=hold;volume=target;looping=loop
        val p=MediaPlayer();player=p
        p.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
        p.setOnPreparedListener{if(player===p){ready=true;p.isLooping=looping;p.setVolume(0f,0f);if(!paused)resume()}}
        p.setOnCompletionListener{if(player===p){paused=true;fadingOut=false;generation++;level=0f;channel?.invokeMethod("musicFinished",key)}}
        p.setOnErrorListener{_,_,_->if(player===p){channel?.invokeMethod("musicUnavailable",key);stop()};true}
        p.setDataSource(url);p.prepareAsync()
    }
    private fun fade(target:Float,done:()->Unit){
        val p=player?:run{done();return}
        val token=++generation
        val from=level
        for(step in 1..20)handler.postDelayed({
            if(player===p&&token==generation){
                try{val x=step/20f;level=from+(target-from)*(x*x*(3-2*x));p.setVolume(level,level);if(step==20)done()}
                catch(_:Exception){stop()}
            }
        },step*40L)
    }
    private fun pause(result:MethodChannel.Result?){
        paused=true
        if(result!=null)waiters.add(result)
        val p=player
        if(p==null||!ready||!p.isPlaying){finishWaiters();return}
        if(fadingOut)return
        fadingOut=true
        fade(0f){fadingOut=false;if(player===p&&paused)p.pause();finishWaiters()}
    }
    private fun restart(){
        val p=player?:return
        if(!ready)return
        try{p.seekTo(0);paused=true;resume()}catch(_:Exception){stop()}
    }
    private fun resume(){
        if(!paused&&ready&&player?.isPlaying==true&&!fadingOut)return
        paused=false;fadingOut=false
        val p=player?:return
        if(!ready)return
        finishWaiters()
        try{if(!p.isPlaying){level=0f;p.setVolume(0f,0f);p.start()};fade(volume){};handler.removeCallbacks(endWatch);if(!looping)handler.post(endWatch)}
        catch(_:Exception){stop()}
    }
    private fun fadeStop(){
        val p=player
        if(p==null||!ready||!p.isPlaying){stop();return}
        paused=true;fadingOut=true
        fade(0f){if(player===p)stop()}
    }
    fun stop(){
        handler.removeCallbacks(endWatch);generation++;finishWaiters()
        val old=player
        player=null;key=null;ready=false;paused=true;level=0f;fadingOut=false
        try{old?.release()}catch(_:Exception){}
    }
}
