package local.padside.touch;

import android.content.Context;
import android.os.Build;
import android.text.Editable;
import android.text.InputFilter;
import android.text.InputType;
import android.view.KeyEvent;
import android.view.inputmethod.*;
import android.widget.EditText;

// Used only for the optional tablet IME. Its composing range is local.
// Final text goes directly to the Mac. Never mirror the user's Mac text.
final class InlineInput extends EditText {
    interface Target {boolean emit(int action,String value);}
    private Target sink;
    private InputConnection active;
    InlineInput(Context context){
        super(context);
        setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        setImeOptions(EditorInfo.IME_ACTION_NONE|EditorInfo.IME_FLAG_NO_EXTRACT_UI|
            EditorInfo.IME_FLAG_NO_FULLSCREEN|EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        setImportantForAutofill(IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        setSaveEnabled(false);setFilters(new InputFilter[]{new InputFilter.LengthFilter(1024)});
        setCursorVisible(false);setBackground(null);setAlpha(0);setVisibility(GONE);
    }
    void open(Target target){
        close();
        sink=target;setVisibility(VISIBLE);requestFocus();
    }
    void close(){
        active=null;sink=null;getText().clear();clearFocus();setVisibility(GONE);
    }
    @Override public InputConnection onCreateInputConnection(EditorInfo info){
        InputConnection original=super.onCreateInputConnection(info);
        if(original==null||sink==null)return null;
        active=Build.VERSION.SDK_INT>=33?new Current(original):new Relay(original);
        return active;
    }
    private class Relay extends InputConnectionWrapper {
        Relay(InputConnection base){super(base,false);}
        boolean live(){return active==this&&sink!=null&&hasFocus()&&isShown();}
        private boolean command(int kind){return live()&&sink.emit(kind,"");}
        @Override public boolean setComposingText(CharSequence value,int position){
            return live()&&value!=null&&value.length()<=1024&&super.setComposingText(value,position);
        }
        @Override public boolean commitText(CharSequence value,int position){
            if(!live()||value==null||value.length()>1024)return false;
            String text=value.toString();
            // Clear the hidden range before the IME calls finishComposingText.
            super.commitText("",1);getText().clear();
            if(text.isEmpty())return true;
            if(text.equals("\n"))return command(4);
            return live()&&sink.emit(0,text);
        }
        @Override public boolean finishComposingText(){
            if(!live())return false;
            Editable buffer=getText();
            int lo=BaseInputConnection.getComposingSpanStart(buffer),hi=BaseInputConnection.getComposingSpanEnd(buffer);
            String value=lo>=0&&hi>lo&&hi<=buffer.length()?buffer.subSequence(lo,hi).toString():"";
            super.finishComposingText();buffer.clear();
            return value.isEmpty()||(live()&&sink.emit(0,value));
        }
        @Override public boolean deleteSurroundingText(int before,int after){
            if(!live())return false;
            if(length()!=0)return super.deleteSurroundingText(before,after);
            return before==1&&after==0&&command(1);
        }
        @Override public boolean deleteSurroundingTextInCodePoints(int before,int after){
            if(!live())return false;
            if(length()!=0)return super.deleteSurroundingTextInCodePoints(before,after);
            return before==1&&after==0&&command(1);
        }
        @Override public boolean sendKeyEvent(KeyEvent event){
            if(!live()||event==null||!event.hasNoModifiers())return false;
            if(event.getAction()==KeyEvent.ACTION_UP)return true;
            if(event.getAction()!=KeyEvent.ACTION_DOWN)return false;
            switch(event.getKeyCode()){
                case KeyEvent.KEYCODE_DEL:
                    if(length()>0){Editable e=getText();e.delete(Character.offsetByCodePoints(e,e.length(),-1),e.length());return true;}
                    return command(1);
                case KeyEvent.KEYCODE_DPAD_LEFT:return length()==0&&command(2);
                case KeyEvent.KEYCODE_DPAD_RIGHT:return length()==0&&command(3);
                case KeyEvent.KEYCODE_ENTER:return length()>0?finishComposingText():command(4);
                default:
                    int c=event.getUnicodeChar();
                    return c>=32&&Character.isValidCodePoint(c)&&commitText(new String(Character.toChars(c)),1);
            }
        }
        @Override public boolean performEditorAction(int action){
            return length()>0?finishComposingText():command(4);
        }
        @Override public void closeConnection(){
            if(active==this)active=null;
            super.closeConnection();
        }
    }
    private final class Current extends Relay {
        Current(InputConnection base){super(base);}
        @Override public boolean commitText(CharSequence v,int position,TextAttribute attr){return commitText(v,position);}
        @Override public boolean setComposingText(CharSequence v,int position,TextAttribute attr){return setComposingText(v,position);}
    }
}
