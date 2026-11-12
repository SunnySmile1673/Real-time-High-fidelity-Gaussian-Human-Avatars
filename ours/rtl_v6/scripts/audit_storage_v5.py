from pathlib import Path
import re,json,collections,csv,hashlib
R=Path(__file__).resolve().parents[1];p=R/'build/compile/asic-interface/top.vvp';scopes={};sid=None;arrays=[]
for line in p.open(errors='replace'):
 m=re.match(r'(S_\w+) \.scope \w+, "([^"]+)" "([^"]+)".*?(?:, (S_\w+))?;',line)
 if m:
  sid,n,k,parent=m.groups();scopes[sid]={'name':n,'kind':k,'parent':parent,'params':{}}
 m=re.match(r'P_\w+ \.param/l "([^"]+)" .*?, \+C4<([01]+)>;',line)
 if m and sid in scopes:scopes[sid]['params'][m[1]]=int(m[2],2)
 m=re.match(r'\w+ \.array "([^"]+)", (-?\d+) (-?\d+), (-?\d+) (-?\d+);',line)
 if m:
  n,hi,lo,wh,wl=m.groups();arrays.append(dict(scope=sid,name=n,depth=abs(int(hi)-int(lo))+1,width=abs(int(wh)-int(wl))+1))
def path(i):
 if i not in scopes:return ''
 s=scopes[i];return (path(s['parent'])+'.' if s['parent'] in scopes else '')+s['name']
MIN_MACRO_BITS=128*64
large_exceptions={
 ('skegs_top.u10.dma','retired_write_identity'):('parallel identity match','Each owner compares eight live history tokens against its own write stream.'),
 ('skegs_top.u05','param_tag'):('lane-local two-slot cache','48 independent lanes each compare two tags in parallel; each lane stores 288 tag bits.'),
 ('skegs_top.u05','params'):('lane-local two-slot cache','48 independent lanes each select one of two payloads on the pool issue path; each lane stores 232 payload bits.'),
 ('skegs_top.u05','unknown_error'):('lane-local event mailbox','One pending 232-bit event per lane with local busy/pending state and global arbitration.'),
 ('skegs_top.u10.key_leases','tag'):('parallel identity match','Parallel matching for lease lookup, cancellation and retirement.'),
 ('skegs_top.u10.key_leases','descriptor'):('parallel range match','Participates in the live lease overlap scan and selection.'),
 ('skegs_top.u10.key_leases','start'):('parallel range match','Participates in the live lease overlap scan and selection.'),
 ('skegs_top.u10.regions','canceled_tag'):('parallel identity match','Parallel cancellation history match on request and cancel channels.'),
 ('skegs_top.u10.regions','base'):('parallel range match','Participates in region configuration and parallel input/image address checks.'),
 ('skegs_top.u10.access_control','queued_tag'):('parallel identity match','Queues expose tags for concurrent cancellation and visibility checks.'),
 ('skegs_top.u10.access_control','tp'):('active transaction metadata','In-flight transaction metadata is used by identity checks and separate issue/completion paths.'),
 ('skegs_top.u10.dma','request'):('active transaction metadata','Request identity is compared across live DMA slots while independent owners consume data/events.'),
}
by=collections.defaultdict(lambda:dict(instances=0,bits=0))
for a in arrays:
 a['hierarchy']=path(a.pop('scope'))
 a['logical_bits']=a['width']*a['depth']
 k=a['hierarchy'].split('.')[1] if '.' in a['hierarchy'] else 'top'
 by[k]['instances']+=1
 by[k]['bits']+=a['logical_bits']
 key=(a['hierarchy'],a['name'])
 if key==('skegs_top.u04.net','scores'):
  a['status']='SIMULATION_ONLY'
  a['audit']='Testbench score capture; excluded by synopsys translate_off.'
 elif key in large_exceptions:
  a['status'],a['audit']=large_exceptions[key]
 elif a['logical_bits']>=MIN_MACRO_BITS:
  a['status']='UNCLASSIFIED_LARGE_ARRAY'
  a['audit']='Review required against payload memory and control/operand ports.'
 elif '.clusters[' in a['hierarchy'] and a['name']=='published':
  a['status']='LOCAL_OPERAND_REGISTERS'
  a['audit']='64 words per cluster retained for concurrent result observation and fixed-program operands.'
 elif a['name']=='mem' and a['depth']<=16:
  a['status']='SHALLOW_QUEUE'
  a['audit']='Per-channel queue; logical storage is smaller than one existing macro.'
 else:
  a['status']='REGISTER_ARRAY_REMAINS'
  a['audit']='Below one 8192-bit supported macro per elaborated array. See module scope and dimensions.'
wrappers=[]
for i,s in scopes.items():
 if s['kind'] in ('skegs_sram','skegs_sram_masked'):
  q=s['params'];w=dict(hierarchy=path(i),width=q['WIDTH'],depth=q['DEPTH'],read_mode='one-edge synchronous, hold when disabled',read_ports=1,write_ports=1,write_mask='bit enable' if s['kind']=='skegs_sram_masked' else 'full entry',physical_macros=q['NB']*q['NS'],macro_width=q['PW'],macro_depth=q['PD']);w['stored_logical_bits']=w['width']*w['depth'];w['physical_bits']=w['physical_macros']*q['PW']*q['PD'];w['utilization']=w['stored_logical_bits']/w['physical_bits'];w['same_address_RW']='output not relied upon; conservative project model X';wrappers.append(w)
report={'scope':'default final skegs_top ASIC interface elaboration only; no TB/vendor model','compiled_artifact_sha256':hashlib.sha256(p.read_bytes()).hexdigest(),'arrays':arrays,'total_array_bits':sum(a['logical_bits'] for a in arrays)}
(R/'reports/elaborated_register_arrays.json').write_text(json.dumps(report,indent=2));(R/'reports/storage_module_summary.json').write_text(json.dumps(dict(by),indent=2))
with (R/'reports/storage_remaining.csv').open('w',newline='',encoding='utf-8-sig') as f:
 w=csv.DictWriter(f,fieldnames=list(arrays[0]));w.writeheader();w.writerows(arrays)
sb=sum(w['stored_logical_bits'] for w in wrappers)
rb=report['total_array_bits']
sim_bits=sum(a['logical_bits'] for a in arrays if a['status']=='SIMULATION_ONLY')
remaining_large=[a for a in arrays if a['logical_bits']>=MIN_MACRO_BITS]
unclassified=[a for a in remaining_large if a['status']=='UNCLASSIFIED_LARGE_ARRAY']
summary={
 'SRAM_wrappers':wrappers,
 'macro_count':sum(w['physical_macros'] for w in wrappers),
 'stored_SRAM_logical_bits_including_fixed_padding':sb,
 'register_array_bits':rb,
 'simulation_only_array_bits':sim_bits,
 'SRAM_fraction_of_these_array_bits':sb/(sb+rb),
 'SRAM_fraction_excluding_explicit_simulation_only_arrays':sb/(sb+rb-sim_bits),
 'SRAM_physical_bits':sum(w['physical_bits'] for w in wrappers),
 'capacity_scope':'Default ASIC interface elaboration. Logical wrapper dimensions include fixed padding. Register vectors outside arrays, logic and area are outside this denominator.',
 'large_array_screen_bits_per_instance':MIN_MACRO_BITS,
 'large_array_screen_basis':'One minimum supported macro (128 x 64). This inventory screen is not a contract-defined threshold. Parallel control and flattened lane-local slots are shown individually.',
 'remaining_large_elaborated_arrays':remaining_large,
 'large_address_indexed_payload_arrays_remaining':unclassified,
 'r01_named_large_payload_arrays_mapped':not unclassified,
 'all_large_data_arrays_SRAM_under_payload_screen':not unclassified,
 'full_port_lifetime_audit_complete':False,
}
(R/'reports/final_storage_audit.json').write_text(json.dumps(summary,indent=2))
print('SRAM',sb,'register arrays',rb,'fraction',round(sb/(sb+rb),4),
      'macros',summary['macro_count'],'unclassified large arrays',len(unclassified))
