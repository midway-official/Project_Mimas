#include "Vsim_top.h"
#include <array>
#include <fstream>
#include <iostream>
#include <random>
#include <stdexcept>
#include <vector>
#include <string>
using namespace std;
using Word = uint32_t;
template<size_t N> vector<array<Word,N>> rows(const string& path) {
    ifstream f(path); if (!f) throw runtime_error("missing "+path);
    vector<array<Word,N>> v; array<Word,N> a;
    while(f>>hex>>a[0]) {
        for(size_t i=1;i<N;i++) if(!(f>>hex>>a[i])) throw runtime_error("short row");
        v.push_back(a);
    }
    return v;
}
int main(int argc,char** argv) {
    if(argc < 3) return 2;
    Verilated::commandArgs(argc, argv);
    const bool profile = argc >= 4 && string(argv[3]) == "--profile";
    string dir=argv[1]; mt19937 rng(stoul(argv[2]));
    vector<Word> mem(1<<20);
    for(auto a: rows<2>(dir+"/image")) mem.at(a[0]/4)=a[1];
    auto trace=rows<3>(dir+"/trace"), stores=rows<3>(dir+"/stores");
    auto mmio_reads=rows<1>(dir+"/mmio_reads");
    Vsim_top d;
    bool pending=false, blocked=false;
    array<Word,4> held{};
    Word response=0; int wait=0,dual=0,ooo=0,branches=0,branch_wait=0;
    int expected_queued=0, hits=0, misses=0, kept=0, discarded=0, draining=0, prefetch=0;
    const bool main_program=dir.substr(dir.find_last_of('/')+1)=="main";
    const bool divdual_program=dir.substr(dir.find_last_of('/')+1)=="divdual";
    const bool recovery_program=dir.substr(dir.find_last_of('/')+1)=="recovery";
    const bool capacity_program=dir.substr(dir.find_last_of('/')+1)=="capacity";
    vector<int> issue_cycles[3];
    size_t retired=0, writes=0;
    int dual_retire=0, same_parity=0, load_wait=0, load_with_alu=0;
    int dual_divisions=0, dual_div_issues=0, repairs=0, killed_writers=0, nested=0;
    int first_dispatch=-1;
    size_t reads=0;
    int young_first=0, killed_loads=0, killed_stores=0, slot_loads=0, slot_stores=0;
    int device_predictions=0;
    uint64_t released_tags=0, reused_tags=0;
    uint64_t allocated=0;
    int full_with_no_tags=0, wrapped_retirements=0;
    for(int cycle=0;cycle<150000;cycle++) {
        d.clk=0; d.reset=cycle<3;
        d.requ_ready=profile ? cycle >= 1030 : rng()%4!=0;
        d.resp_valid=pending && wait==0; d.resp_rdata=response; d.eval();
        if (!d.reset && d.popped && first_dispatch < 0) first_dispatch=cycle;
        array<Word,4> bus={d.requ_addr,d.requ_type,d.requ_wstrb,d.requ_wdata};
        if(blocked && (!d.requ_valid || bus!=held)) throw runtime_error("unstable request");
        blocked=d.requ_valid && !d.requ_ready; held=bus;
        if((!d.reset && d.violation) || d.requ_exdat) throw runtime_error("rename/ROB invariant or exclusive flag");
        if(d.reset) expected_queued=0;
        else {
            if(d.queued!=expected_queued || d.popped>d.queued || d.queued+d.pushed>4)
                throw runtime_error("instruction FIFO occupancy");
            misses+=d.misses;
            hits+=d.branch_commits-d.misses;
            if(d.flush) {
                if(d.pushed!=0) throw runtime_error("enqueue during redirect");
                discarded+=d.queued-d.popped;
                draining+=d.flush_during_refill;
            } else if(d.branches) kept+=d.queued-d.popped;
            prefetch+=d.prefetch_during_branch;
            expected_queued=d.flush ? 0 : d.queued+d.pushed-d.popped;
        }
        if(d.resp_valid && d.resp_ready) pending=false;
        if(wait>0) --wait;
        if(d.requ_valid && d.requ_ready) {
            if(pending || d.requ_addr%4) throw runtime_error("bad request");
            pending=true; wait=profile ? 0 : (d.requ_addr>=65536 ? 25 : 0)+rng()%7;
            Word& word=mem.at(d.requ_addr/4); response=word;
            if (!d.requ_type && d.requ_addr>=0x3ff000) {
                if (reads>=mmio_reads.size() || mmio_reads[reads++][0]!=d.requ_addr)
                    throw runtime_error("unexpected MMIO read");
            }
            if(d.requ_type) {
                Word mask=0; for(int k=0;k<4;k++) if(d.requ_wstrb>>k&1) mask|=255u<<(8*k);
                array<Word,3> actual={d.requ_addr,d.requ_wstrb,d.requ_wdata&mask};
                if(writes>=stores.size() || stores[writes++]!=actual) throw runtime_error("wrong store");
                word=(word&~mask)|actual[2];
            }
        }
        if(!d.reset) {
            if(d.wb_collision) throw runtime_error("same physical destination on both write ports");
            if(d.commit_second && !d.commit) throw runtime_error("second retirement without head");
            dual_retire+=d.commit_second;
            same_parity+=d.same_parity_wb;
            dual_divisions+=d.dual_div;
            dual_div_issues+=d.issue_div==3;
            repairs+=d.recover; killed_writers+=d.wrong_writeback; nested+=d.nested_branches;
            young_first+=d.younger_branch_first;
            device_predictions+=d.device_prediction;
            killed_loads+=d.killed_load; killed_stores+=d.killed_store;
            slot_loads+=d.delay_load; slot_stores+=d.delay_store;
            reused_tags |= released_tags & d.allocated_tags;
            released_tags |= d.squashed_tags;
            allocated |= d.allocated_tags;
            full_with_no_tags += d.rob_full && d.tags_exhausted;
            wrapped_retirements += d.retire_wrap;
            load_wait+=d.lsu_wait;
            load_with_alu+=d.lsu_with_alu;
        }
        for(int lane=0;!d.reset && lane<2 && retired<trace.size();lane++) {
            if(!(lane==0 ? d.commit : d.commit_second)) break;
            Word dest=lane==0 ? d.commit_rd : d.commit_rd1;
            array<Word,3> actual={lane==0 ? d.commit_pc : d.commit_pc1, dest,
                                 dest ? (lane==0 ? d.commit_value : d.commit_value1) : 0};
            if(trace[retired]!=actual) {
                cerr<<"commit "<<retired<<" got "<<hex<<actual[0]<<" "<<actual[1]<<" "<<actual[2];
                for(auto x:trace[retired]) cerr<<" "<<hex<<x;
                cerr<<endl; return 1;
            }
            retired++;
        }
        for(int k=0;k<2;k++) {
            Word pc=k==0 ? d.issue_pc0 : d.issue_pc1;
            if(!d.reset && ((d.issue_valid>>k)&1) && pc>=0x10 && pc<=0x18)
                issue_cycles[(pc-0x10)/4].push_back(cycle);
        }
        if(!d.reset) {dual+=d.dual; ooo+=d.ooo; branches+=d.branch_commits; branch_wait+=d.branch_wait;}
        if(retired==trace.size()) {
            if(writes!=stores.size()) throw runtime_error("missing stores");
            if (capacity_program) {
                cout<<"full_rob_with_no_free_tags="<<full_with_no_tags
                    <<" dual_retire_across_wrap="<<wrapped_retirements
                    <<" allocated_tag_47="<<((allocated>>47)&1)<<endl;
                if (!full_with_no_tags || !wrapped_retirements || !(allocated & (uint64_t{1}<<47)))
                    throw runtime_error("missing expanded capacity coverage");
            }
            if(reads!=mmio_reads.size()) throw runtime_error("missing MMIO reads");
            if(divdual_program && (!dual_divisions || !dual_div_issues))
                throw runtime_error("dual division test did not use both ALUs in one cycle");
            if(main_program && !profile && (!dual_retire || !same_parity || !dual || !ooo || !branch_wait || !hits || !misses || !prefetch || !repairs))
                throw runtime_error("missing branch, FIFO or out-of-order coverage");
            if(main_program && !profile) {
                if(issue_cycles[1].size()<2 || issue_cycles[2].size()<2 ||
                   issue_cycles[2][1]>=issue_cycles[1][1]) throw runtime_error("load-use OOO demo");
                for(int j=0;j<3;j++) {
                    cout<<" PC=0x"<<hex<<(16+4*j)<<dec<<" issues";
                    for(auto c:issue_cycles[j]) cout<<" "<<c;
                }
                cout<<endl;
            }
            cout<<dir<<" cycles="<<cycle<<" retired="<<retired<<" stores="<<writes
                <<" dual="<<dual<<" younger_issued_first="<<ooo<<" branches="<<branches<<" branch_operand_wait="<<branch_wait
                <<" hits="<<hits<<" misses="<<misses<<" fifo_kept="<<kept<<" fifo_discarded="<<discarded
                <<" dual_retire="<<dual_retire<<" same_parity_writeback="<<same_parity
                <<" recoveries="<<repairs<<" squashed_finished_writer="<<killed_writers<<" nested_cycles="<<nested
                <<" simultaneous_division="<<dual_divisions
                <<" simultaneous_div_issue="<<dual_div_issues
                <<" load_wait="<<load_wait<<" load_with_alu="<<load_with_alu
                <<" flush_during_refill="<<draining<<" prefetch_during_branch="<<prefetch<<endl;
            if (recovery_program) {
                cout<<"younger_miss_before_older_resolution_cycles="<<young_first
                    <<" squashed_loads="<<killed_loads<<" squashed_stores="<<killed_stores
                    <<" delay_load_recoveries="<<slot_loads<<" delay_store_recoveries="<<slot_stores
                    <<" reused_squashed_tags="<<__builtin_popcountll(reused_tags)
                    <<" verified_mmio_reads="<<reads<<" predicted_device_target="<<device_predictions<<endl;
                if (!nested || !young_first || !repairs || !killed_writers || !killed_loads ||
                    !killed_stores || !slot_loads || !slot_stores || !reused_tags || !device_predictions)
                    throw runtime_error("missing directed branch recovery coverage");
            }
            if (profile) {
                const int cycles=cycle-first_dispatch+1;
                cout<<"First dispatch to last retirement: "<<retired<<" instructions / "
                    <<cycles<<" CPU cycles = "<<double(retired)/cycles<<" IPC\n";
            }
            d.clk=1; d.eval(); d.final();
            return 0;
        }
        d.clk=1; d.eval();
    }
    cerr<<"timeout, retired="<<retired<<endl; return 1;
}
