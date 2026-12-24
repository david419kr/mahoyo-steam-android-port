#pragma once
namespace steam_checkpoint_cases {
static void run(){
    Program p;p.push(9);p.op(0x12a);p.dialogue(0);
    const auto firstPc=48+p.words.size()*4-4;
    p.dialogue(1);p.op(0xf4);
    Fixture f(std::move(p));f.command("textSpeed","0");
    auto start=f.firstComplete();f.command("advance");f.command("save","2");
    const auto slot=f.root/"savedata/slot2.whs",common=f.root/"savedata/shared.whp";
    const auto before=mahoyo::save::read(slot).vm,progress=mahoyo::save::read(common).hostExtra;
    auto call=[&](const char* name,const std::string& payload){return std::string(woh_command(f.handle,name,payload.c_str()));};
    const auto exported=call("steamInspect","2");
    check(boolean(exported,"ok")&&number(exported,"section")==1&&number(exported,"page")==9&&number(exported,"textId")==1,"steamInspect reports the slot checkpoint");
    const auto request=std::to_string(firstPc)+" test.whs";
    const auto stage=f.root/"savedata/steam-import-test.whs";
    f.extraFiles.push_back(stage);
    for(const auto& bad:{"1_0.chs 1 "+request,"1_0.chs 0 "+request+" 0 0 0 0 14",
                         "1_0.chs 0 "+std::to_string(firstPc)+" ../slot2.whs",
                         "1_0.chs 0 "+std::to_string(firstPc+4)+" test.whs"}){
        check(!boolean(call("steamImport",bad),"ok")&&!fs::exists(stage),"mismatched or unsafe checkpoints must not be staged");
    }
    const auto good="1_0.chs 0 "+request+" 0 0 0 0 0";
    const auto position=call("steamImport",good);
    check(boolean(position,"ok")&&number(position,"modulePc")==firstPc&&number(position,"textId")==0,"Steam PC includes CHS header and points at the text opcode");
    check(!boolean(call("steamImport",good),"ok"),"no silent staging file overwrite");
    check(mahoyo::save::read(slot).vm==before&&mahoyo::save::read(common).hostExtra==progress&&number(woh_snapshot(f.handle),"textLine")==2,"Steam staging preserves live scene, slots and common progress");
    fs::copy_file(stage,slot,fs::copy_options::overwrite_existing);
    check(number(f.command("load","2"),"textLine")==number(start,"textLine")&&number(f.command("advance"),"textLine")==2,"staged checkpoint loads at exact line then advances");
    f.passed=true;

    auto intermission=teatimeProgram(13);
    auto at=std::find(intermission.words.begin(),intermission.words.end(),0x13cu);
    const auto modalPc=48+size_t(at-intermission.words.begin())*4;
    Fixture modal(std::move(intermission));
    auto input="1_0.chs -1 "+std::to_string(modalPc)+" modal.whs";
    auto result=std::string(woh_command(modal.handle,"steamImport",input.c_str()));
    check(boolean(result,"ok")&&number(result,"textId")==-1&&number(result,"opcode")==0x13c,"intermission checkpoint has no dialogue ID");
    fs::rename(modal.root/"savedata/steam-import-modal.whs",modal.root/"savedata/slot2.whs");
    check(waiting(modal.command("load","2"),"teatime"),"intermission loads into the modal");
    modal.passed=true;
}
}
