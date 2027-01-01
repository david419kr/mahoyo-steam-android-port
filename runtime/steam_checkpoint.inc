    // Steam's section IDs, in the order of the 249 module bindings in
    // the Steam 1.1 chapter table. These are not the Archive menu indices.
    static int steamSection(const std::string& module) {
        static constexpr const char* names[]={
            "start_script.chs", "1_0.chs", "1_1.chs", "1_2.chs", "1_3.chs", "1_4.chs",
            "1_5.chs", "1dot5_1.chs", "1dot5_2.chs", "1dot5_3.chs", "1dot5_4.chs", "2_1.chs",
            "2_2.chs", "2_3.chs", "2_4.chs", "2_5.chs", "3_1.chs", "4_1.chs",
            "4_2.chs", "4_3.chs", "4_4.chs", "5a_1.chs", "5a_10.chs", "5a_11.chs",
            "5a_12.chs", "5a_2.chs", "5a_3.chs", "5a_4.chs", "5a_5.chs", "5a_6.chs",
            "5a_7.chs", "5a_8.chs", "5a_9.chs", "5b_1.chs", "5b_10.chs", "5b_11.chs",
            "5b_12.chs", "5b_13.chs", "5b_14.chs", "5b_15.chs", "5b_16.chs", "5b_2.chs",
            "5b_3.chs", "5b_4.chs", "5b_5.chs", "5b_6.chs", "5b_7.chs", "5b_8.chs",
            "5b_9.chs", "6_1.chs", "6_2.chs", "6_3.chs", "6_4.chs", "6_5.chs",
            "6_6.chs", "6_7.chs", "6_8.chs", "6_9.chs", "7_1.chs", "7_1b.chs",
            "7_2.chs", "7_3.chs", "7_5.chs", "7_6.chs", "7_7.chs", "7_8.chs",
            "7_ex.chs", "8_1.chs", "8_2.chs", "8_3.chs", "8_4.chs", "8_5.chs",
            "8_6.chs", "8_ex.chs", "8dot5.chs", "9_0.chs", "9_1.chs", "9_2.chs",
            "9_3.chs", "9_3c.chs", "9_4.chs", "9_5.chs", "9_6.chs", "9_7.chs",
            "9_8.chs", "a_0.chs", "a_1.chs", "a_2.chs", "a_3.chs", "a_4.chs",
            "a_5.chs", "a_6.chs", "a_7.chs", "a_8.chs", "b_1.chs", "b_2.chs",
            "b_3.chs", "b_4.chs", "b_5.chs", "b_6.chs", "b_7.chs", "b_8.chs",
            "b_9.chs", "c_0.chs", "c_1.chs", "c_10.chs", "c_11.chs", "c_12.chs",
            "c_13.chs", "c_14.chs", "c_15.chs", "c_2.chs", "c_3.chs", "c_4.chs",
            "c_5.chs", "c_5b.chs", "c_5c.chs", "c_6.chs", "c_7.chs", "c_8.chs",
            "c_9.chs", "d_1.chs", "d_2.chs", "d_3.chs", "d_4.chs", "d_5.chs",
            "d_6.chs", "d_7.chs", "d_8.chs", "d_9.chs", "nz1.chs", "nz2.chs",
            "nz3.chs", "nz4.chs", "nz5.chs", "nz6.chs", "opening.chs", "sp1.chs",
            "teatime1.chs", "teatime2.chs", "teatime3.chs", "teatime4.chs", "teatime5a.chs", "teatime5b.chs",
            "teatime6.chs", "teatime7.chs", "teatime8.chs", "teatime9.chs", "teatimea.chs", "teatimeb.chs",
            "teatimec.chs", "wik_b_1.chs", "wik_b_1_a.chs", "wik_b_1_b.chs", "wik_b_2.chs", "wik_b_3.chs",
            "wik_c_1.chs", "wik_c_2.chs", "wik_chap2start.chs", "wik_chap3start.chs", "wik_chap4start.chs", "wik_d_1.chs",
            "wik_d_2.chs", "wik_d_3.chs", "wik_d_a.chs", "wik_e.chs", "wik_f_1.chs", "wik_f_2.chs",
            "wik_f_3.chs", "wik_f_a.chs", "wik_fin.chs", "wik_g_1.chs", "wik_g_2.chs", "wik_g_3.chs",
            "wik_g_a.chs", "wik_h_1.chs", "wik_h_2.chs", "wik_h_3.chs", "wik_h_a.chs", "wik_i.chs",
            "wik_j.chs", "wik_k.chs", "wik_l_1.chs", "wik_l_2.chs", "wik_m_1.chs", "wik_m_a.chs",
            "wik_n_1.chs", "wik_n_1_a.chs", "wik_n_2.chs", "wik_nap.chs", "wik_noroom.chs", "wik_o.chs",
            "wik_p_1.chs", "wik_p_2.chs", "wik_q_1.chs", "wik_q_2.chs", "wik_q_a.chs", "wik_r_1.chs",
            "wik_r_2.chs", "wik_robby.chs", "wik_room.chs", "wik_s_1.chs", "wik_s_2.chs", "wik_s_3.chs",
            "wik_s_4.chs", "wik_s_5.chs", "wik_s_a.chs", "wik_t_1.chs", "wik_t_2.chs", "wik_titlein.chs",
            "wik_u_1.chs", "wik_u_2.chs", "wik_v_1.chs", "wik_v_2.chs", "wik_w_35.chs", "wik_wakeup.chs",
            "wik_wxyz.chs", "wik_x_2.chs", "wik_y.chs", "wik_z_3.chs", "wik_select_a.chs", "wik_select_b.chs",
            "wik_select_c.chs", "wik_select_d.chs", "wik_select_e.chs", "wik_select_f.chs", "wik_select_g.chs", "wik_select_h.chs",
            "wik_select_i.chs", "wik_select_j.chs", "wik_select_k.chs", "wik_select_l.chs", "wik_select_m.chs", "wik_select_n.chs",
            "wik_select_o.chs", "wik_select_p.chs", "wik_select_q.chs", "wik_select_r.chs", "wik_select_s.chs", "wik_select_t.chs",
            "wik_select_u.chs", "wik_select_v.chs", "wik_select_w.chs", "wik_select_x.chs", "wik_select_y.chs", "wik_select_z.chs",
            "archive.chs", "staffroll.chs", "test_script.chs",
        };
        const auto key=lower(module);
        auto it=std::find(std::begin(names),std::end(names),key);
        if(it==std::end(names))throw mahoyo::save::Error("Unsupported Steam script module");
        return int(it-std::begin(names));
    }
    // Unlike the running VM, a Steam slot identifies the opcode itself and
    // counts bytes from the beginning of the CHS file, including its header.
    static uint32_t steamOpcode(const std::vector<uint8_t>& script,uint32_t pc) {
        if(pc>script.size()||script.size()-pc<4)throw mahoyo::save::Error("Invalid Steam checkpoint offset");
        auto op=uint32_t(script[pc])|uint32_t(script[pc+1])<<8|uint32_t(script[pc+2])<<16|uint32_t(script[pc+3])<<24;
        if(op!=0x140&&op!=0x13c)throw mahoyo::save::Error("Unsupported Steam checkpoint type");
        return op;
    }
    static std::string steamPosition(const Machine& vm,uint32_t line,uint32_t op) {
        const auto& name=vm.moduleName();
        std::ostringstream out;
        out<<"{\"ok\":true,\"module\":"<<quote(name)<<",\"modulePc\":"<<(vm.filePc()-4)
           <<",\"textId\":"<<(op==0x140?int64_t(line)-1:-1)<<",\"section\":"<<steamSection(name)
           <<",\"page\":"<<vm.variable(0x462)<<",\"opcode\":"<<op<<'}';
        return out.str();
    }
    void startCheckpointModule(const std::string& module,int archiveMode,int entry,int returnMode,int checkpoint) {
        play(module,false);
        machine->setVariable(24,archiveMode);
        machine->setVariable(26,entry);
        machine->setVariable(500,returnMode);
        machine->setVariable(459,checkpoint);
        if(returnMode&&entry){archiveReplay=entry;archiveCheckpoint=checkpoint;}
        pump();
    }
    std::string steamCheckpoint(const std::string& command,const std::string& payload,const std::filesystem::path &folder = {}) {
        using Error=mahoyo::save::Error;
        std::istringstream request(payload);
        std::string extra;
        if(command=="steamInspect"){
            int slot;
            if(!(request>>slot)||request>>extra||slot<1||slot>ManualSlotCount)throw Error("Invalid Steam export slot");
            auto doc=mahoyo::save::read(folder.empty()?savePath(slot):folder/savePath(slot).filename());
            Machine vm(*this);vm.loadState(doc.vm);
            steamSection(vm.moduleName());
            auto op=steamOpcode(loadModule(vm.moduleName()),vm.filePc()-4);
            return steamPosition(vm,doc.textLine,op);
        }
        std::string module,leaf;
        int textId;
        uint32_t pc;
        if(!(request>>module>>textId>>pc>>leaf)||
           leaf.size()<5||leaf.size()>68||leaf.substr(leaf.size()-4)!=".whs"||
           leaf.substr(0,leaf.size()-4).find_first_not_of("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_-")!=std::string::npos)
            throw Error("Invalid Steam import request");
        // Only the branch selectors that survive a module boundary are
        // portable. Keep the rest of the VM and its stack entirely local.
        int story=0,archiveMode=0,archiveEntry=0,returnMode=0,checkpoint=0;
        const bool hasContext=!(request>>std::ws).eof();
        if(hasContext){
            if(!(request>>story>>archiveMode>>archiveEntry>>returnMode>>checkpoint)||request>>extra||
               story < -128||story>127||(story<0&&story > -103)||
               archiveMode<0||archiveMode>1||archiveEntry<0||archiveEntry>73||
               returnMode<0||returnMode>1||checkpoint<0||checkpoint>13)
                throw Error("Invalid Steam checkpoint context");
        }
        const auto section=steamSection(module);
        const auto op=steamOpcode(loadModule(module),pc);
        if(op==0x140?(textId<0||size_t(textId)>=table.size()):textId!=-1)throw Error("Invalid Steam checkpoint text");
        auto stage=(folder.empty()?savePath(1).parent_path():folder)/("steam-import-"+leaf);
        if(std::filesystem::exists(stage))throw Error("Steam staging file already exists");

        // Replay with the verified local scripts. Never jump to a cloud-supplied
        // PC, run cloud-supplied instructions, or adopt the temporary VM.
        auto path=root.u8string();
        auto next=std::make_unique<Runtime>(path.c_str(),languageAssets.edition().c_str(),languageAssets.current().c_str(),true);
        if(!next->error.empty())throw Error("Steam replay metadata unavailable");
        next->command("textSpeed","0");
        if(hasContext)next->startCheckpointModule(module,archiveMode,archiveEntry,returnMode,checkpoint);
        else next->play(module);
        HistoryReplayDriver driver(*next);
        const auto until=std::chrono::steady_clock::now()+std::chrono::seconds(45);
        for(size_t step=0;step<250000;++step){
            if(std::chrono::steady_clock::now()>until)throw Error("Steam replay time limit exceeded");
            if(!next->error.empty()||!next->machine||next->machine->instructionsExecuted()>100000000)
                throw Error("Steam replay failed");
            auto& vm=*next->machine;
            if(steamSection(vm.moduleName())!=section)break;
            const bool atTarget=vm.filePc()-4==pc&&
                ((op==0x140&&next->wait=="input")||(op==0x13c&&next->intermission.active()));
            if(atTarget&&next->canSaveNow()){
                if(op==0x140&&(next->historySources.empty()||
                   mahoyo::text::resolveReferences(next->historySources.back().raw,next->table).lastId!=textId))
                    throw Error("Steam checkpoint text mismatch");
                if(hasContext&&(vm.variable(23)!=story||vm.variable(24)!=archiveMode||
                   vm.variable(26)!=archiveEntry||vm.variable(500)!=returnMode||vm.variable(459)!=checkpoint))
                    throw Error("Steam checkpoint context mismatch");
                // A replay generation must not displace newer local common data.
                next->flushShared();
                next->sharedState.generation=0;
                auto doc=next->saveDocument();
                auto result=steamPosition(vm,doc.textLine,op);
                std::filesystem::create_directories(stage.parent_path());
                mahoyo::save::writeAtomic(stage,doc);
                return result;
            }
            if(atTarget&&op==0x13c)driver.advanceTime(100);
            else driver.step(atTarget);
            next->snapshot();
        }
        throw Error("Steam checkpoint not reached");
    }
