package com.edde746.plezy

import android.media.MediaPlayer
import android.media.AudioAttributes
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Independent, foreground-only Plex series ambience. */
internal object VisionSeriesTheme {
    private val handler=Handler(Looper.getMainLooper())
    private var player:MediaPlayer?=null
    private var key:String?=null
    private var ready=false
    private var paused=true
    private var volume=0.3f
    private var fadeGeneration=0
    fun register(messenger:BinaryMessenger){
        MethodChannel(messenger,"com.guatifo.plezy/series_theme").setMethodCallHandler{call,result->
            try{
                when(call.method){
                    "open" -> {
                        open(call.argument<String>("key")!!,call.argument<String>("url")!!,
                            (call.argument<Double>("volume")?:0.3).toFloat().coerceIn(0f,1f),
                            call.argument<Boolean>("paused")?:false)
                        result.success(null)
                    }
                    "pause" -> {pause();result.success(null)}
                    "resume" -> {resume();result.success(null)}
                    "stop" -> {stop();result.success(null)}
                    else -> result.notImplemented()
                }
            }catch(_:Exception){stop();result.error("THEME","Música no disponible",null)}
        }
    }
    private fun open(id:String,url:String,target:Float,hold:Boolean){
        volume=target
        if(key==id&&player!=null){
            if(hold)pause() else resume()
            return
        }
        stop()
        key=id;paused=hold;volume=target
        val p=MediaPlayer()
        player=p
        p.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
        p.setOnPreparedListener{
            if(player!==p)return@setOnPreparedListener
            ready=true
            p.isLooping=true
            if(!paused)resume()
        }
        p.setOnErrorListener{_,_,_->if(player===p)stop();true}
        p.setDataSource(url)
        p.prepareAsync()
    }
    private fun pause(){
        paused=true;fadeGeneration++
        val p=player?:return
        if(ready)try{p.setVolume(0f,0f);if(p.isPlaying)p.pause()}catch(_:Exception){stop()}
    }
    private fun resume(){
        paused=false
        val p=player?:return
        if(!ready)return
        try{
            if(p.isPlaying){p.setVolume(volume,volume);return}
            p.setVolume(0f,0f);p.start()
            val generation=++fadeGeneration
            for(step in 1..8)handler.postDelayed({
                if(player===p&&!paused&&generation==fadeGeneration){
                    try{val v=volume*step/8f;p.setVolume(v,v)}catch(_:Exception){}
                }
            },step*45L)
        }catch(_:Exception){stop()}
    }
    fun stop(){
        fadeGeneration++
        val old=player
        player=null;key=null;ready=false;paused=true
        try{old?.release()}catch(_:Exception){}
    }
}
