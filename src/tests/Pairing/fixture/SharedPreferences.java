package android.content;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/** Models atomic editor writes and Android's in-memory update on a failed disk commit. */
public final class SharedPreferences {
    private final Map<String,Object> values=new HashMap<>();
    public boolean failNext;
    public boolean contains(String name){return values.containsKey(name);}
    public String getString(String name,String fallback){return (String)values.getOrDefault(name,fallback);}
    public int getInt(String name,int fallback){return (Integer)values.getOrDefault(name,fallback);}
    @SuppressWarnings("unchecked")
    public Set<String> getStringSet(String name,Set<String> fallback){
        return new HashSet<>((Set<String>)values.getOrDefault(name,fallback));
    }
    public Editor edit(){return new Editor();}
    public final class Editor {
        final Map<String,Object> updates=new HashMap<>();
        public Editor putString(String name,String value){updates.put(name,value);return this;}
        public Editor putInt(String name,int value){updates.put(name,value);return this;}
        public Editor putStringSet(String name,Set<String> value){updates.put(name,new HashSet<>(value));return this;}
        public Editor remove(String name){updates.put(name,null);return this;}
        public boolean commit(){
            for(var item:updates.entrySet()){
                if(item.getValue()==null)values.remove(item.getKey());
                else values.put(item.getKey(),item.getValue());
            }
            boolean success=!failNext;
            failNext=false;
            return success;
        }
    }
}
