from pathlib import Path
import re,json
R=Path(__file__).resolve().parents[1]
s=(R/'m06_cluster.v').read_text(encoding='utf8')
body=s[s.index('case(program)'):s.index(' always @(posedge clk)begin',s.index('case(program)'))]
phys=lambda a:480+a-900 if a>=900 else a
mul={i:set(map(int,re.findall(r'mdst\['+str(i)+r'\]=(\d+)',body))) for i in range(12)}
add={i:set(map(int,re.findall(r'adst\['+str(i)+r'\]=(\d+)',body))) for i in range(12)}
copy=set(phys(int(a)) for a in re.findall(r'copy_dst=(\d+)',body));special=set(map(int,re.findall(r'special_dst=(\d+)',body)))
lines=['// Generated finite-source writeback; regenerate with M06/scripts/generate_local_writeback.py']
stats=[]
for a in range(544):
 sources=[]
 if a<128:sources.append((f'load_valid&&!busy&&load_addr==10\'d{a}','load_data'))
 if a in copy:sources.append((f'state==1&&kind==2&&phys(copy_dst)=={a}','copy_value'))
 for i in range(12):
  if a in mul[i]:sources.append((f'state==2&&((|mo)||(|ao))&&maskm[{i}]&&md[{i}]==10\'d{a}',f'my[{i}]'))
  if a in add[i]:sources.append((f'state==2&&((|mo)||(|ao))&&maska[{i}]&&ad[{i}]==10\'d{a}',f'ay[{i}]'))
 if a in special:sources.append((f'state==3&&sdone&&special_dst==10\'d{a}','sy'))
 if sources:
  lines+=['always @(posedge clk) if(rst_n)begin']+[f' if({c})r[{a}]<={v};' for c,v in sources]+['end']
 stats.append({'word':a,'sources':len(sources)})
(R/'m06_local_writeback.vh').write_text('\n'.join(lines)+'\n',encoding='utf8')
(R/'scripts/writeback_sources.json').write_text(json.dumps(stats,indent=2))
print('finite data connections',sum(x['sources'] for x in stats),'versus generic 24*544 arithmetic sources')
