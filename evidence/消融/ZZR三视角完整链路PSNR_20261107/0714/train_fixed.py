"""One fixed configuration, one fixed final checkpoint; no GT selection."""
import argparse,sys,pathlib,json,time,collections,gc
P=pathlib.Path('/root/autodl-tmp/code/v11');OLD=pathlib.Path('/tmp/black_a128_20261103');D=pathlib.Path('/root/autodl-tmp/experiment_data/experiments/zzr_full_psnr_20261107/0714')
import black_a128_training_support as old
torch,np,core,network=old.torch,old.np,old.core,old.network
Image,gsplat,cv2=old.Image,old.gsplat,old.cv2
p=argparse.ArgumentParser();p.add_argument('--width',type=int,default=256);p.add_argument('--steps',type=int,default=40000);p.add_argument('--render-steps',type=int,default=8000);p.add_argument('--extended-train',action='store_true');p.add_argument('--full-training',action='store_true');p.add_argument('--initial-checkpoint',type=pathlib.Path);p.add_argument('--gate-quantile',type=float,default=.10);args=p.parse_args()
folder=D/(f'wide{args.width}'+('_fullrange' if args.full_training else '_extended' if args.extended_train else ''));folder.mkdir(parents=True,exist_ok=True)
profile=f'medium_a{args.width}';network.PROFILES[profile]=([63,192,128],args.width)
inp=pathlib.Path('/root/autodl-tmp/experiment_data/datasets/avatarrex_zzr_0714');cp=pathlib.Path('/root/autodl-tmp/experiment_data/models/avatarrex_22010714_20k/chkpnt120000.pth')
a=core.RealAssetProvider(P).load(cp,'cuda');a.pop('optimizer_states',None);a.pop('scheduler_states',None)
sm=np.load(inp/'smpl_params.npz',allow_pickle=False);n=len(sm['global_orient'])
poses=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((n,9)),sm['left_hand_pose'],sm['right_hand_pose']],1).astype('float32')
seq={'pose':torch.tensor(poses,device='cuda'),'Rh':torch.eye(3,device='cuda').repeat(n,1,1),'Th':torch.tensor(sm['transl'],dtype=torch.float32,device='cuda')}
source=pathlib.Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full/frozen_v11_a128.pt')
if args.extended_train and (D/f'wide{args.width}/best_student.pt').exists():source=D/f'wide{args.width}/best_student.pt'
if args.initial_checkpoint:source=args.initial_checkpoint
if not source.exists():source=OLD/'white_jacket/student_medium_a40_gate0475.pt'
saved=torch.load(source,map_location='cuda',weights_only=True)
initial_source_asset=saved['asset_sha256']
net=network.Student(300,profile,30,saved['state']['part_ids']).cuda()
state=net.state_dict();oldwidth=saved['state']['w1'].shape[1]
if oldwidth>args.width:
    importance=saved['state']['w2'].norm(dim=1)*saved['state']['w1'].norm(dim=2)
    ids=importance.topk(args.width,dim=1).indices.sort(dim=1).values
    saved['state']['w1']=saved['state']['w1'].gather(1,ids[:,:,None].expand(-1,-1,128))
    saved['state']['b1']=saved['state']['b1'].gather(1,ids)
    saved['state']['w2']=saved['state']['w2'].gather(2,ids[:,None,:].expand(-1,30,-1))
    oldwidth=args.width
for k,v in saved['state'].items():
    if state[k].shape==v.shape:state[k].copy_(v)
    elif k=='w1':state[k][:,:oldwidth].copy_(v)
    elif k=='b1':state[k][:,:oldwidth].copy_(v)
    elif k=='w2':state[k].zero_();state[k][:,:,:oldwidth].copy_(v)
    else:raise ValueError(k)
net.load_state_dict(state);net.threshold=None
torch.manual_seed(20261026+args.width)
center=torch.cat([old.teacher_batch(a,seq['pose'][i:min(i+40,1901),3:66]) for i in range(0,1901,40)]).mean(0)
asset=dict(a);old.recenter(asset,center,net)
student=old.OriginalFront(asset,net);teacher=old.OriginalFront(a)
cam=json.loads((inp/'calibration_full.json').read_text())['22010714']
mat=np.eye(4,dtype='float32');mat[:3,:3]=np.array(cam['R']).reshape(3,3);mat[:3,3]=cam['T']
view=torch.tensor(mat,device='cuda')[None];knp=np.array(cam['K'],dtype='float32').reshape(3,3);K=torch.tensor(knp,device='cuda')[None]
dist=np.array(cam['distCoeff'],dtype='float32');W,H=Image.open(inp/'22010714/00001800.jpg').size
bg=torch.ones(1,3,device='cuda')
def render(s):
    colors=(s['sh0'][:,0]*.28209479177387814+.5).clamp_min(0)
    return gsplat.rasterization(means=s['world_xyz'],quats=None,scales=None,opacities=s['opacity'],colors=colors,viewmats=view,Ks=K,width=W,height=H,near_plane=.1,packed=False,backgrounds=bg,covars=s['world_covariance'])[0][0].clamp(0,1)
validation_ids=[];gts={};teacher_images={};baseline_ps=[]
for i in validation_ids:
    ip=D/f'validation_data/images/cam00/{i:08d}.jpg';mp=D/f'validation_data/masks/cam00/{i:08d}.jpg'
    im=np.array(Image.open(ip).convert('RGB'));mask=np.array(Image.open(mp))
    if np.abs(dist).sum()>=1e-4:im=cv2.undistort(im,knp,dist);mask=cv2.undistort(mask,knp,dist)
    if mask.ndim==3:mask=mask[:,:,0]
    im=im.astype('float32')/255;im[mask<=128]=1
    gts[i]=torch.tensor(im,device='cuda')
    with torch.no_grad():teacher_images[i]=render(teacher(*(seq[k][i] for k in ['pose','Rh','Th']))).half()
    baseline_ps.append(float(-10*np.log10(max(float((teacher_images[i].double()-gts[i].double()).square().mean()),1e-30))))
baseline_mean=0.;tick=time.perf_counter();history=[];checks=[];best_drop=1e30;best_teacher=-1e30
train_ids=list(range(1400))+(list(range(1437,1800)) if args.extended_train else [])
if args.full_training:train_ids=list(range(1901))
train_count=len(train_ids)
protocol={'architecture':{'trunks':[63,192,128],'parts':6,'anchors':300,'adapter_width':args.width},
    'profile':profile,'asset_sha256':a['asset_sha256'],'initialization_sha256':core.file_hash(source),
    'train_frame_ids':train_ids,'validation_frames':validation_ids,'test_frames':[1800,1900],
    'gt_used_for_gradients':False,'validation_used_for_selection':False,'test_used_for_selection':False,
    'teacher_supervision_includes_test_poses':args.full_training,
    'seed':20261026+args.width,'objective':'fixed final checkpoint at 20000 field steps + 2000 gate steps + 3000 render steps; no early stopping or PSNR selection',
    'initialization_note':'cross-subject a128 warm start, then all fixed training stages on this subject; not reuse of other subject outputs', 'initial_source_asset_sha256':initial_source_asset, 'parameter_count':sum(x.numel() for x in net.parameters()),'source_sha256':core.file_hash(pathlib.Path(__file__))}
def validate(stage,step):
    global best_drop,best_teacher
    with torch.no_grad():
        ps=[];tp=[];net.trace.clear()
        for i in validation_ids:
            pred=render(student(*(seq[k][i] for k in ['pose','Rh','Th'])))
            for ref,dest in [(gts[i],ps),(teacher_images[i],tp)]:dest.append(float(-10*np.log10(max(float((pred.double()-ref.double()).square().mean()),1e-30))))
        row={'stage':stage,'step':step,'baseline_gt_psnr':baseline_mean,'student_gt_psnr':float(np.mean(ps)),
            'drop_db':baseline_mean-float(np.mean(ps)),'teacher_psnr':float(np.mean(tp)),
            'threshold':net.threshold,'active_adapters':float(np.mean([r['adapter_count'] for r in net.trace])),
            'seconds':time.perf_counter()-tick}
        net.trace.clear();checks.append(row);old.dump(folder/'validation_history.json',checks);print('VALIDATION',json.dumps(row),flush=True)
        # Do not deploy all-on; keep an operating gate and a measurable skipped subset.
        if net.threshold is not None and row['active_adapters']<299.9 and row['drop_db']<best_drop:
            best_drop=row['drop_db'];best_teacher=row['teacher_psnr']
            torch.save({'state':old.cpu_pack(net.state_dict()),'asset_sha256':a['asset_sha256'],
                'profile':profile,'offline_recenter_coeff':center.cpu(),
                'training':{'thresholds':{'deployed':net.threshold,'0.475':net.threshold},'protocol':protocol,'selected_validation':row}},folder/'best_student.pt')
        return row
raw=seq['pose'][train_ids,3:66]
aug=raw.repeat(6,1)
aug[train_count:3*train_count]+=torch.randn_like(aug[train_count:3*train_count])*.025
aug[3*train_count:]+=torch.randn_like(aug[3*train_count:])*.05
labels=torch.cat([old.teacher_batch(a,aug[i:i+40]) for i in range(0,len(aug),40)])-center
std=labels[:train_count].std(0).clamp_min(.01)
bases=torch.cat([a['scaling_bs'],a['rotation_bs'],a['opacity_bs'][:,:,None],a['sh0_bs'].flatten(2)],2)
cw=torch.tensor([1.,1.,1.,.1,.1,.1,.1,.1,3.,3.,3.],device='cuda')
def loss_field(err):
    gids=torch.randint(0,20000,(512,),device='cuda');vids=a['nbr_gs'][gids].flatten()
    vc=(err[:,a['nbr_vtft'][vids],15:]*a['nbr_vtft_wght'][vids][None,:,:,None]).sum(2)
    dv=torch.einsum('bvk,vkc->bvc',vc,a['dxyz_bs'][vids]).reshape(len(err),512,3,3)
    xyz=(dv*a['nbr_gs_invdist'][gids][None,:,:,None]).sum(2)/a['nbr_gs_invdist'][gids].sum(1)[None,:,None]
    ac=(err[:,a['nbr_gsft'][gids],:15]*a['nbr_gsft_wght'][gids][None,:,:,None]).sum(2)
    val=torch.einsum('bnk,nkc->bnc',ac,bases[gids])
    return (err/std).square().mean()+1e4*xyz.square().mean()+(val.square()*cw).mean()
params=[v for k,v in net.named_parameters() if not k.startswith(('summary.','embedding.','gate.'))]
torch.set_grad_enabled(True);opt=torch.optim.Adam(params,lr=3e-4)
for it in range(1,args.steps+1):
    if it==args.steps//2:
        for group in opt.param_groups:group['lr']=1e-4
    ids=torch.randint(0,len(aug),(16,),device='cuda')
    # Half of each batch is the actual training trajectory.
    ids[:8]=torch.randint(0,train_count,(8,),device='cuda')
    s,ad,_=old.components(net,aug[ids]);loss=loss_field(s+ad-labels[ids])
    opt.zero_grad();loss.backward();torch.nn.utils.clip_grad_norm_(params,10.);opt.step()
    if it%500==0:print('FIELD',it,float(loss.detach()),time.perf_counter()-tick,flush=True)
torch.set_grad_enabled(False)
# Train the existing importance gate, then choose a conservative 10% training quantile.
for k,v in net.named_parameters():v.requires_grad_(k.startswith(('summary.','embedding.','gate.')))
gateparams=[v for v in net.parameters() if v.requires_grad];opt=torch.optim.Adam(gateparams,lr=.002)
torch.set_grad_enabled(True)
for it in range(2000):
    ids=torch.randint(0,train_count,(16,),device='cuda');s,ad,score=old.components(net,raw[ids])
    loss=(score-torch.log1p(ad.detach().norm(dim=-1))).square().mean()
    opt.zero_grad();loss.backward();opt.step()
with torch.no_grad():
    scores=torch.cat([old.components(net,raw[i:i+40])[2].flatten() for i in range(0,train_count,40)])
    net.threshold=float(torch.quantile(scores,args.gate_quantile))
protocol['gate_training_quantile']=args.gate_quantile
for k,v in net.named_parameters():v.requires_grad_(not k.startswith(('summary.','embedding.','gate.')))
params=[v for v in net.parameters() if v.requires_grad]
torch.set_grad_enabled(False)
cache=collections.OrderedDict();opt=torch.optim.Adam(params,lr=3e-5)
torch.set_grad_enabled(True)
for it in range(1,args.render_steps+1):
    idx=train_ids[int(torch.randint(0,train_count,(1,)))];values=[seq[k][idx] for k in ['pose','Rh','Th']]
    if idx not in cache:
        with torch.no_grad():cache[idx]=render(teacher(*values)).half()
        if len(cache)>128:cache.popitem(last=False)
    pred=render(student(*values));loss=(pred-cache[idx].float()).square().mean()*1000
    opt.zero_grad();loss.backward();torch.nn.utils.clip_grad_norm_(params,1.);opt.step();net.trace.clear()
    if it%200==0:print('RENDER',it,float(loss.detach())/1000,time.perf_counter()-tick,flush=True)
    if it==args.render_steps//2:
        for group in opt.param_groups:group['lr']=1e-5
torch.set_grad_enabled(False)
protocol.update(field_steps=args.steps,gate_steps=2000,render_steps=args.render_steps,
    completed_render_steps=it,checkpoint_selection='fixed last step',deployed_threshold=net.threshold)
torch.save({'state':old.cpu_pack(net.state_dict()),'asset_sha256':a['asset_sha256'],
    'profile':profile,'offline_recenter_coeff':center.cpu(),
    'training':{'thresholds':{'deployed':net.threshold,'0.475':net.threshold},'protocol':protocol}},folder/'final_student.pt')
old.dump(folder/'protocol.json',protocol)
print('FIXED_TRAINING_COMPLETE',str(folder/'final_student.pt'),flush=True)
