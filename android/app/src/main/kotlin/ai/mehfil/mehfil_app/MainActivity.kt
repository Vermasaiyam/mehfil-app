package ai.mehfil.mehfil_app

import com.ryanheise.audioservice.AudioServiceActivity

// AudioServiceActivity (not the default FlutterActivity) so hardware media
// buttons and the lock-screen controls are routed into the audio service.
class MainActivity : AudioServiceActivity()
