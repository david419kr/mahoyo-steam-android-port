package org.mahoyo.port;

import java.util.*;

/** Map manual slots one-to-one. On collision leave both originals in place
 * and use free opposite-side slots for each copy. Never propagate deletes. */
final class SteamCloudPlan {
    enum Action { NONE, PULL, PUSH, CONFLICT }
    final int[] remote;
    final Action[] actions;

    boolean hasTransfers() {
        for(Action action:actions)if(action==Action.PULL||action==Action.PUSH)return true;
        return false;
    }

    SteamCloudPlan(int[] previous,String[] local,String[] cloud,String[] lastLocal,String[] lastCloud) {
        remote=previous.clone();
        actions=new Action[remote.length];
        Set<Integer> used=new HashSet<>();
        for(int i=1;i<remote.length;i++){
            int other=remote[i];
            if(other<=0||other>=remote.length||!used.add(other))throw new IllegalArgumentException("Invalid slot pairing");
            String a=local[i],b=cloud[other];
            if(a==null)actions[i]=b==null||b.equals(lastCloud[i])?Action.NONE:Action.PULL;
            else if(b==null)actions[i]=a.equals(lastLocal[i])?Action.NONE:Action.PUSH;
            else if(a.equals(lastLocal[i]))actions[i]=b.equals(lastCloud[i])?Action.NONE:Action.PULL;
            else actions[i]=b.equals(lastCloud[i])?Action.PUSH:Action.CONFLICT;
        }
        for(int i=1;i<remote.length;i++){
            if(actions[i]!=Action.CONFLICT)continue;
            for(int j=1;j<remote.length;j++){
                if(local[j]!=null || cloud[remote[j]]!=null || actions[j]!=Action.NONE)continue;
                int occupied=remote[i];remote[i]=remote[j];remote[j]=occupied;
                actions[i]=Action.PUSH;actions[j]=Action.PULL;
                break;
            }
        }
    }
}
