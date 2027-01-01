package local.padside.touch;
final class InviteChecks {
    static void check(boolean ok){if(!ok)throw new AssertionError();}
    public static void main(String[] args){
        AirInvite invite=new AirInvite();
        byte[] first=new byte[65],changed=new byte[65];
        first[0]=changed[0]=4;changed[3]=1;
        check(!invite.pending());
        check(!invite.begin(0,100,first)&&!invite.begin(5,100,null)&&!invite.begin(5,100,new byte[64]));
        check(invite.begin(4,100,first)&&!invite.begin(5,100,first));
        check(!invite.accept(4,200,first,false,true));
        check(!invite.accept(4,200,first,true,false));
        check(!invite.accept(4,200,changed,true,true));
        check(!invite.accept(4,200,null,true,true));
        check(!invite.accept(5,200,first,true,true));
        check(!invite.accept(4,99,first,true,true));
        check(!invite.accept(4,100+AirInvite.WINDOW,first,true,true));
        invite.clear();
        check(!invite.accept(4,200,first,true,true));
        check(invite.begin(7,300,first));
        first[3]=1;
        check(!invite.accept(7,310,first,true,true));
        first[3]=0;
        check(invite.accept(7,310,first,true,true)&&!invite.pending());
        check(!invite.accept(7,311,first,true,true));
        System.out.println("PASS only one current, unexpired, trusted stream with unchanged wireless pair and eligible display");
    }
}
