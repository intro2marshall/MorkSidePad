package local.padside.touch;

import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Set;

/** Public keys and user labels only. A label or its abbreviated ID never grants access. */
final class LanPairHosts {
    private static final int LIMIT=16;
    private static final String[] FAMILIES={"Mac","MacBook Air","MacBook Pro","Mac mini","Mac Studio","Mac Pro","iMac","MacBook"};
    static final class Entry {
        final String id, name, encoded;
        Entry(String encoded,String name) {
            byte[] point=decode(encoded);
            if(point==null)throw new IllegalArgumentException();
            this.encoded=encoded;
            id=identifier(point);
            this.name=label(name,id);
        }
        String record(){return encoded+"|"+name;}
    }

    private final LinkedHashMap<String,Entry> computers=new LinkedHashMap<>();
    private String selected;

    LanPairHosts(Set<String> history,String legacyOrSelected) {
        // The v1 "peer" entry doubles as the selected public key. An upgrade
        // therefore neither forgets the first computer nor picks a new one.
        if(decode(legacyOrSelected)!=null){
            Entry old=new Entry(legacyOrSelected,null);
            computers.put(old.id,old);
            selected=old.id;
        }
        if(history==null)return;
        ArrayList<String> sorted=new ArrayList<>(history);
        sorted.removeAll(Collections.singleton(null));
        Collections.sort(sorted);
        for(String record:sorted){
            int separator=record.indexOf('|');
            if(separator!=88 || record.length()>180)continue;
            try{
                Entry entry=new Entry(record.substring(0,separator),record.substring(separator+1));
                Entry present=computers.get(entry.id);
                if((present!=null && present.encoded.equals(entry.encoded)) ||
                   (present==null && computers.size()<LIMIT))computers.put(entry.id,entry);
            }catch(IllegalArgumentException invalid){/* Corrupt entries must not become trusted. */}
        }
    }

    static byte[] decode(String encoded) {
        if(encoded==null || encoded.length()!=88)return null;
        try{
            byte[] point=Base64.getDecoder().decode(encoded);
            if(point.length!=65 || point[0]!=4 || !encode(point).equals(encoded))return null;
            LanProtocol.publicKey(point);
            return point;
        }catch(GeneralSecurityException|IllegalArgumentException invalid){return null;}
    }
    static String encode(byte[] point){return Base64.getEncoder().encodeToString(point);}
    static String identifier(byte[] point) {
        try{
            return LanPairProtocol.hex(MessageDigest.getInstance("SHA-256").digest(point),6);
        }catch(GeneralSecurityException impossible){throw new IllegalStateException(impossible);}
    }
    private static String label(String input,String id){
        String value=input==null ? "":input.replaceAll("[\\p{Cc}\\p{Cf}|]","").trim();
        if(value.isEmpty())return "Mac · "+id.substring(0,6);
        return value.codePointCount(0,value.length())>32 ? value.substring(0,value.offsetByCodePoints(0,32)):value;
    }
    String selectedId(){return selected==null?"":selected;}
    String selectedKey(){return selected==null?null:computers.get(selected).encoded;}
    List<Entry> entries(){
        ArrayList<Entry> result=new ArrayList<>(computers.values());
        result.sort((a,b)->a.id.equals(b.id)?0:a.id.equals(selected)?-1:b.id.equals(selected)?1:
            a.name.equals(b.name)?a.id.compareTo(b.id):a.name.compareToIgnoreCase(b.name));
        return result;
    }
    Set<String> records(){
        HashSet<String> records=new HashSet<>();
        for(Entry entry:computers.values())records.add(entry.record());
        return records;
    }
    boolean remember(byte[] point){return remember(point,0);}
    boolean remember(byte[] point,int family) {
        String encoded=encode(point);
        if(decode(encoded)==null)return false;
        Entry fresh=new Entry(encoded,null);
        Entry known=computers.get(fresh.id);
        // Never replace an existing key on a short-id collision.
        if(known==null){
            if(computers.size()>=LIMIT)return false;
            computers.put(fresh.id,fresh);
        }else if(!known.encoded.equals(encoded))return false;
        if(family>0 && family<FAMILIES.length && (known==null || known.name.equals(fresh.name)))
            rename(fresh.id,FAMILIES[family]+" · "+fresh.id.substring(0,6));
        selected=fresh.id;
        return true;
    }
    boolean select(String id){
        if(!computers.containsKey(id))return false;
        selected=id;
        return true;
    }
    boolean forget(String id){
        if(computers.remove(id)==null)return false;
        if(id.equals(selected))selected=null;
        return true;
    }
    boolean rename(String id,String name){
        Entry entry=computers.get(id);
        if(entry==null)return false;
        computers.put(id,new Entry(entry.encoded,name));
        return true;
    }
}
