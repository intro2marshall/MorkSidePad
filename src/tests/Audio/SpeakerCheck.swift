import AppKit
import CoreAudio
@main enum SpeakerCheck {
 static func main(){
    print("Built-in speakers ready:",PlaybackScan.speakers,"single built-in stream:",PlaybackScan.speakerUID != nil, "existing output:",PlaybackScan.hasOutput())
    if let uid=PlaybackScan.speakerUID {
      if #available(macOS 14.2,*) {
         let d=CATapDescription(excludingProcesses:[],deviceUID:uid,stream:0)
         print("Device-only description",d.isExclusive,d.deviceUID==uid,d.stream==0,d.processes.isEmpty)
      }
    }
 }
}
