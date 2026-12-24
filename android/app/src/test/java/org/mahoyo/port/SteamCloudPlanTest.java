package org.mahoyo.port;

import org.junit.Test;
import static org.junit.Assert.*;
import static org.mahoyo.port.SteamCloudPlan.Action.*;

public class SteamCloudPlanTest {
    @Test public void firstContactKeepsBothAndSecondRunFollowsThePairing(){
        String[] local={null,"phone","other",null}, steam={null,"pc",null,null}, empty=new String[4];
        SteamCloudPlan plan=new SteamCloudPlan(new int[]{0,1,2,3},local,steam,empty,empty);
        assertArrayEquals(new int[]{0,3,2,1},plan.remote);
        assertArrayEquals(new SteamCloudPlan.Action[]{null,PUSH,PUSH,PULL},plan.actions);
        String[] previous={null,"phone","other","imported"};
        String[] uploaded={null,"fromPhone","fromOther","pc"};
        SteamCloudPlan next=new SteamCloudPlan(plan.remote,new String[]{null,"phone","saved-again","imported"},
                new String[]{null,"pc","fromOther","pc-new"},previous,uploaded);
        assertArrayEquals(new SteamCloudPlan.Action[]{null,PULL,PUSH,NONE},next.actions);
    }

    @Test public void onlyChangesToPairedSlotsNeedATransfer(){
        int[] pairs={0,2,1};
        String[] phone={null,"a","b"},steam={null,"pcB","pcA"},previous={null,"pcA","pcB"};
        assertFalse(new SteamCloudPlan(pairs,phone,steam,phone,previous).hasTransfers());
        assertTrue(new SteamCloudPlan(pairs,phone,new String[]{null,"newB","pcA"},phone,previous).hasTransfers());
        assertTrue(new SteamCloudPlan(pairs,new String[]{null,"changed","b"},steam,phone,previous).hasTransfers());
    }

    @Test public void noDestructiveResolutionWhenFullOrDeleted(){
        SteamCloudPlan result=new SteamCloudPlan(new int[]{0,1,2},
                new String[]{null,"edited",null},new String[]{null,"also-edited","kept"},
                new String[]{null,"local","removed"},new String[]{null,"old","kept"});
        assertFalse(result.hasTransfers());
        assertEquals(CONFLICT,result.actions[1]);
        assertEquals(NONE,result.actions[2]);
    }

    @Test public void nativeLoaderCanPopBothStateCaches()throws Exception{
        byte[] vm=new byte[80574];vm[0]=1;vm[4096]=3;vm[80572]=43;
        byte[] packed=SteamSaveCodec.checkpoint(vm);
        java.nio.ByteBuffer dcfs=SteamSaveCodec.wrap(SteamSaveCodec.unpack(packed));
        assertEquals(2,dcfs.getInt(16));
        assertEquals(dcfs.getInt(20),dcfs.getInt(24));
        assertArrayEquals(vm,SteamSaveCodec.latest(packed));
        int size=dcfs.getInt(20);
        byte[] single=SteamSaveCodec.buffer(24+size).put(dcfs.array(),0,16)
                .putInt(1).putInt(size).put(dcfs.array(),28,size).array();
        assertThrows(java.io.IOException.class,()->SteamSaveCodec.latest(SteamSaveCodec.pack(single)));
        packed[packed.length-1]^=1;
        assertThrows(java.io.IOException.class,()->SteamSaveCodec.latest(packed));
    }
}
