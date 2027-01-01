import Foundation
import SQLite3

/// A read-only, per-session index. Session caches never outlive the panel.
final class PadPinyin {
    struct Choice: Equatable {
        let text: String
        let reading: String
        let used: Int
    }
    private struct Word {
        let text: String
        let reading: String
        let score: Int
    }
    private var db: OpaquePointer?
    private var statement: OpaquePointer?
    private var cache = [String:[Word]]()
    // Optional pictographs never displace the first text candidate. These
    // are standard Unicode characters, rendered with the system emoji font.
    private static let pictographs = [
        "你好":"👋","再见":"👋","谢谢":"🙏","收到":"👌","好的":"👌","开心":"😄",
        "哈哈":"😂","晚安":"🌙","早上好":"☀️","生日快乐":"🎂","恭喜":"🎉",
        "爱你":"❤️","我爱你":"❤️","加油":"💪","咖啡":"☕️","鼓掌":"👏","赞":"👍"
    ]
    static let maxKeys = 48
    static let maxChoices = 96
    static let table = Array("22233344455566677778889999".utf8)
    static func digits(_ s:String) -> String {
        String(decoding:s.utf8.map{ (97...122).contains($0) ? table[Int($0-97)] : $0 },as:UTF8.self)
    }
    static var bundled:URL? { Bundle.main.url(forResource:"PadPinyin",withExtension:"sqlite") }
    init?(url:URL?) {
        guard let url, url.isFileURL else{return nil}
        var database:OpaquePointer?
        guard sqlite3_open_v2(url.path,&database,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil)==SQLITE_OK else{
            sqlite3_close(database);return nil
        }
        sqlite3_exec(database,"PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA cache_size=-768;",nil,nil,nil)
        var query:OpaquePointer?
        guard sqlite3_prepare_v2(database,"SELECT entries FROM idx WHERE code=?1",-1,&query,nil)==SQLITE_OK else{
            sqlite3_close(database);return nil
        }
        db=database;statement=query
        guard words("enihao").first?.text=="你好" else{return nil}
    }
    deinit {sqlite3_finalize(statement);sqlite3_close(db)}
    private func words(_ key:String)->[Word] {
        if let value=cache[key]{return value}
        guard let statement else{return []}
        let rows:[Word] = key.withCString { c in
            defer{sqlite3_reset(statement);sqlite3_clear_bindings(statement)}
            guard sqlite3_bind_text(statement,1,c,-1,nil)==SQLITE_OK,
                  sqlite3_step(statement)==SQLITE_ROW,let data=sqlite3_column_text(statement,0) else{return []}
            return String(cString:data).split(separator:"\n").prefix(160).compactMap{line in
                let parts=line.split(separator:":")
                guard parts.count==3,let score=Int(parts[2]) else{return nil}
                return Word(text:String(parts[0]),reading:String(parts[1]),score:score)
            }
        }
        if cache.count>=1024 {cache.removeAll(keepingCapacity:true)}
        cache[key]=rows
        return rows
    }
    private struct Path {
        let text:String
        let reading:String
        let score:Int
    }
    /// A small beam keeps whole phrases, short completions and alternate segmentations
    /// available. A chosen prefix consumes only its own syllables.
    func candidates(_ input:String)->[Choice] {
        let raw=Array(input.utf8)
        guard !raw.isEmpty,raw.count<=Self.maxKeys else{return []}
        let numeric=raw[0]>=50 && raw[0]<=57
        var letters=[UInt8](), ends=[Int](), cuts=Set<Int>()
        for (idx,byte) in raw.enumerated(){
            if byte==39 {
                guard !letters.isEmpty,!cuts.contains(letters.count) else{return []}
                cuts.insert(letters.count);ends[ends.count-1]=idx+1;continue
            }
            guard numeric ? (50...57).contains(byte) : (97...122).contains(byte) else{return []}
            letters.append(byte);ends.append(idx+1)
        }
        let n=letters.count
        guard n>0 else{return []}
        func key(_ i:Int,_ j:Int)->String {String(decoding:letters[i..<j],as:UTF8.self)}
        func matches(_ reading:String,_ i:Int,_ j:Int)->Bool {
            if cuts.isEmpty{return true}
            var bounds=Set<Int>(),p=i
            for byte in reading.utf8{if byte==39{bounds.insert(p)}else{p+=1}}
            return cuts.allSatisfy{$0<=i || $0>=j || bounds.contains($0)}
        }
        var paths=Array(repeating:[Path](),count:n+1)
        paths[n]=[Path(text:"",reading:"",score:0)]
        var whole=[Word](),prefixes=[(Int,[Word])]()
        for i in stride(from:n-1,through:0,by:-1) {
            var pool=[Path]()
            for j in (i+1)...min(n,i+32) {
                if i>0 && paths[j].isEmpty {continue}
                let code=key(i,j)
                let exact=words("e"+code).filter{matches($0.reading,i,j)}
                if i==0 && !exact.isEmpty {
                    if j==n {whole=exact}
                    else {prefixes.append((j,exact))}
                }
                if !paths[j].isEmpty {
                    for w in exact.prefix(i==0 ? 6 : 3) {
                        for suffix in paths[j].prefix(3){
                            pool.append(Path(text:w.text+suffix.text,reading:w.reading+(suffix.reading.isEmpty ? "" : "'"+suffix.reading),score:w.score+suffix.score))
                        }
                    }
                }
                if j==n && !cuts.contains(n) {
                    for w in words("p"+code).prefix(6) where matches(w.reading,i,j) {
                        let missing=w.reading.utf8.count - (w.text.count-1) - code.utf8.count
                        let phraseBonus=(i==0 && code.utf8.count>=3 && missing<=2 && w.text.count>=2) ? 1550:0
                        pool.append(Path(text:w.text,reading:w.reading,score:w.score-2200-max(0,missing)*480+phraseBonus))
                    }
                    if !numeric && cuts.isEmpty && code.utf8.count>=2 {
                        for w in words("s"+code).prefix(8) {
                            pool.append(Path(text:w.text,reading:w.reading,score:w.score-4400))
                        }
                    }
                }
            }
            pool.sort{$0.score != $1.score ? $0.score > $1.score : $0.text<$1.text}
            var used=Set<String>()
            for item in pool where used.insert(item.text).inserted {
                paths[i].append(item)
                if paths[i].count >= (i==0 ? 30 : 4) {break}
            }
        }
        var result=[Choice](),seen=Set<String>()
        func add(_ text:String,_ reading:String,_ length:Int){
            guard result.count<Self.maxChoices,seen.insert(text).inserted else{return}
            result.append(Choice(text:text,reading:reading,used:ends[length-1]))
        }
        // Prefer exact dictionary words but let everyday phrases beat obscure single characters.
        if n>1,let top=whole.first,top.score > -14800 {add(top.text,top.reading,n)}
        let floor=(paths[0].first?.score ?? 0)-14200
        if let lead=result.first,let icon=Self.pictographs[lead.text] {
            add(icon,lead.reading,n)
        }
        for item in paths[0].prefix(8) where item.score>=floor {add(item.text,item.reading,n)}
        for item in whole.prefix(12) {add(item.text,item.reading,n)}
        for (length,rows) in prefixes.reversed() {
            for item in rows.prefix(4){add(item.text,item.reading,length)}
        }
        for item in paths[0].dropFirst(8) where item.score>=floor {add(item.text,item.reading,n)}
        for item in whole {add(item.text,item.reading,n)}
        for (length,rows) in prefixes.reversed(){
            for item in rows.prefix(16){add(item.text,item.reading,length)}
        }
        return result
    }
}
