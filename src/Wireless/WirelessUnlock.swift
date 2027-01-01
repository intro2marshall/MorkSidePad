import Foundation
import Network

// Lives only in this controller, for one completed Wi-Fi session. Discovery
// is not authorization. The new TLS session must still match the saved peer,
// and the unlocked Pad must accept this exact one-shot request.
final class WirelessUnlock {
    let peer:LANPeer
    let id:Data
    private var browser:NWBrowser?
    private var onResult:((Bool)->Void)?

    init?(peer:LANPeer,id:Data) {
        guard LANWire.valid(LANWire.resumeNotice,id) else{return nil}
        self.peer=peer
        self.id=id
    }

    func matches(_ endpoint:NWEndpoint)->Bool {
        guard case .service(let name,let type,let domain,_)=endpoint else{return false}
        return name==LANPolicy.resumeService(id) && (type=="_padside._tcp" || type=="_padside._tcp.") &&
            (domain=="local." || domain=="local")
    }

    func watch(_ result:@escaping(Bool)->Void) {
        guard browser==nil else{return}
        let parameters=NWParameters.tcp
        parameters.prohibitedInterfaceTypes=[.loopback,.cellular,.other]
        parameters.includePeerToPeer=false
        let search=NWBrowser(for:.bonjour(type:"_padside._tcp",domain:"local."),using:parameters)
        browser=search
        onResult=result
        search.browseResultsChangedHandler={ [weak self] results,_ in
            guard let self,results.contains(where:{self.matches($0.endpoint)}) else{return}
            finish(true)
        }
        search.stateUpdateHandler={ [weak self] state in
            if case .failed=state {self?.finish(false)}
        }
        search.start(queue:.main)
    }

    private func finish(_ found:Bool){
        let result=onResult
        cancel()
        result?(found)
    }
    func cancel(){
        onResult=nil
        browser?.cancel()
        browser=nil
    }
    deinit{browser?.cancel()}
}
