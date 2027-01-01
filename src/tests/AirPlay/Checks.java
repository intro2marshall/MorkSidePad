package local.padside.touch;
final class Checks {
    private static void require(boolean condition){if(!condition)throw new AssertionError();}
    public static void main(String[] args)throws Exception{
        java.nio.file.Path dir=java.nio.file.Files.createTempDirectory("padside-air-fixture-");
        java.nio.file.Path file=dir.resolve("senders-v1.bin");
        try{
            byte[] a=new byte[32],b=new byte[32];a[0]=1;b[0]=2;
            AirClients clients=new AirClients(dir.toFile());
            require(!clients.hasClients()&&!clients.sameSender()&&!clients.recognized());
            require(!clients.client(null,false)&&!clients.client(new byte[31],true));
            require(!clients.client(a,false)&&!clients.client(a,true));
            clients.challenged();
            require(!clients.client(new byte[32],true)&&clients.client(a,true));
            require(!clients.hasClients()&&clients.save()&&!java.nio.file.Files.exists(file));
            clients.next();require(!clients.client(a,false));
            clients.challenged();
            require(clients.client(a,true)&&!clients.client(b,true));
            require(!clients.picture()&&!clients.hasClients());
            clients.next();clients.challenged();
            require(clients.client(a,true)&&clients.picture()&&clients.sameSender()&&clients.save());
            require(!clients.recognized());
            require(java.nio.file.Files.size(file)==36);
            clients=new AirClients(dir.toFile());
            require(clients.hasClients()&&!clients.client(b,false)&&clients.client(a,false));
            require(clients.recognized()&&!clients.sameSender()&&!clients.picture()&&clients.sameSender());
            clients.challenged();require(!clients.recognized());
            clients.next();require(!clients.sameSender());
            clients.challenged();require(clients.client(b,true)&&clients.picture()&&!clients.sameSender()&&clients.save());
            clients.next();require(clients.client(b,false)&&!clients.picture()&&!clients.sameSender());
            clients.next();require(clients.client(a,false)&&!clients.picture()&&clients.sameSender());
            require(!clients.client(b,false)&&!clients.sameSender()&&!clients.recognized());
            require(clients.forget()&&!clients.client(a,false)&&!clients.hasClients());
            require(!java.nio.file.Files.exists(file)&&!clients.save());
            require(!new AirClients(dir.toFile()).client(a,false));
            for(int n:new int[]{0,3,32,35,36,37,550}){
                java.nio.file.Files.write(file,new byte[n]);
                require(!new AirClients(dir.toFile()).hasClients());
            }
            clients=new AirClients(dir.toFile());
            for(int n=1;n<=17;n++){
                clients.next();clients.challenged();byte[] next=new byte[32];next[0]=(byte)n;
                require(clients.client(next,true)&&clients.picture()&&clients.save());
            }
            clients=new AirClients(dir.toFile());
            require(!clients.client(a,false)&&clients.client(b,false));
            require(clients.forget());
            System.out.println("PASS new, pending, changed, ambiguous and returning senders, cold start, revocation, corruption and capacity");
        }finally{
            java.nio.file.Files.deleteIfExists(file);java.nio.file.Files.deleteIfExists(dir);
        }
        AirContinuity state=new AirContinuity();
        java.net.InetAddress pad=java.net.InetAddress.getByName("192.0.2.1");
        java.net.InetAddress mac=java.net.InetAddress.getByName("192.0.2.2");
        java.net.InetAddress guest=java.net.InetAddress.getByName("192.0.2.3");
        AirContinuity.Route expected=new AirContinuity.Route(11,pad,mac);
        require(!state.hold(null,true,2304,1440,5000));
        require(!state.hold(expected,false,2304,1440,5000));
        require(!state.hold(expected,true,1440,2304,5000));
        require(state.hold(expected,true,2304,1440,5000)&&state.waiting());
        require(state.resume(new AirContinuity.Route(11,pad,mac),true,2304,1440,184999));
        require(!state.resume(expected,true,2304,1440,184999));
        for(int i=0;i<9;i++){
            require(state.hold(expected,true,2304,1440,5000));
            AirContinuity.Route r=i==0?null:i==1?new AirContinuity.Route(11,pad,guest):
                i==2?new AirContinuity.Route(12,pad,mac):i==3?new AirContinuity.Route(11,guest,mac):expected;
            if(i==8)state.clear();
            require(!state.resume(r,i!=4,i==5?2880:2304,1440,i==6?4999:i==7?185000:5001));
            require(!state.waiting());
        }
        for(AirContinuity.Rejection reason:AirContinuity.Rejection.values()){
            require(state.hold(expected,true,2304,1440,5000));
            AirContinuity.Route candidate=reason==AirContinuity.Rejection.SENDER?null:
                    reason==AirContinuity.Rejection.ROUTE?new AirContinuity.Route(12,pad,mac):expected;
            require(state.resumeResult(candidate,reason!=AirContinuity.Rejection.BLUETOOTH,
                    reason==AirContinuity.Rejection.DISPLAY?1920:2304,1440,
                    reason==AirContinuity.Rejection.EXPIRED?185000:5001)==reason);
            require(!state.waiting());
        }
        System.out.println("PASS route, network, user release, fresh video dimensions, timeout, one-shot and lost Bluetooth");
        state.keepUntilExit();
        require(state.hold(expected,true,2304,1440,5000));
        require(!state.resume(expected,true,2304,1440,185000));
        for(int i=0;i<6;i++){
            require(state.hold(expected,true,2304,1440,5000));
            state.keepUntilExit();
            if(i==1)state.clear();
            AirContinuity.Route next=i==2?new AirContinuity.Route(11,pad,guest):expected;
            require(state.resume(next,i!=3,i==4?1920:2304,1440,i==5?4999:36_000_000)==(i==0));
            require(!state.waiting());
        }
        require(state.hold(expected,true,2304,1440,5000));
        require(!state.resume(expected,true,2304,1440,185000));
        System.out.println("PASS extended foreground opt-in, timeout by default, revocation, host and size changes");
        byte[] src=java.net.InetAddress.getByName("fe80::1").getAddress();
        byte[] dst=java.net.InetAddress.getByName("fe80::2").getAddress();
        java.net.InetAddress local=java.net.Inet6Address.getByAddress(null,src,4);
        java.net.InetAddress remote=java.net.Inet6Address.getByAddress(null,dst,4);
        AirContinuity.Route v6=new AirContinuity.Route(11,local,remote);
        require(v6.valid()&&state.hold(v6,true,2304,1440,5000));
        require(state.resume(new AirContinuity.Route(11,local,remote),true,2304,1440,6200));
        require(!v6.same(new AirContinuity.Route(12,local,remote)));
        require(!v6.same(new AirContinuity.Route(11,local,java.net.Inet6Address.getByAddress(null,dst,8))));
        for(String invalid:new String[]{"0.0.0.0","127.0.0.1","224.0.0.251","192.0.2.1","::1","ff02::1"}){
            require(!new AirContinuity.Route(11,pad,java.net.InetAddress.getByName(invalid)).valid());
        }
        System.out.println("PASS scoped Bonjour IPv6, switched interfaces and non-unicast rejection");
        for(int f:new int[]{24,30,50,59,60,61,75,90,120,144}){
            AirCadence c=new AirCadence();long t=1234567890;double estimate=0;
            for(int i=0;i<6*f;i++){
                double hz=c.sample(t,true);
                if(hz>0)estimate=hz;
                t+=1_000_000_000L/f;
            }
            require(Math.abs(estimate-f)<.01&&c.preferred==(f>=56&&f<=64?120:144));
            require(c.sample(t+=3_000_000_000L,true)==0);
            for(int i=0;i<470;i++)c.sample(t+=6_944_444L,true);
            require(c.preferred==144);
        }
        System.out.println("PASS 10 source rates, 60fps cadence, idle and recovery to 144");
        AirPacer p=new AirPacer();
        long t=1_000_000_000L,next=0;
        require(p.due(t,true)==t);
        for(int i=1;i<=900;i++){
            long now=t+i*16_666_667L+(i%2==0?1_100_000L:-1_100_000L);
            long due=p.due(now,true);
            require(due>=now&&due-now<16_666_667L);
            if(i>1)require(Math.abs((due-next)-16_666_667L)<=65_000);
            next=due;
        }
        require(p.due(next+5_000_000L,false)==next+5_000_000L);
        require(p.due(next+205_000_000L,true)==next+205_000_000L);
        require(p.due(next+206_000_000L,true)==next+206_000_000L);
        for(int f:new int[]{24,30,50,60,75,90,120,144}){
            for(int i=0;i<900;i++){
                t+=1_000_000_000L/f;
                require(p.due(t,false)==t);
            }
        }
        System.out.println("PASS bounded output timing, gestures, idle, burst, no artificial frames");
    }
}
