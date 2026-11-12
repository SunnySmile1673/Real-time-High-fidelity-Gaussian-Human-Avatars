"""Evaluate one AvatarReX-ZZR checkpoint using the frozen 0710 comparison."""
import argparse
import csv
import gzip
import inspect
import io
import json
import os
from pathlib import Path
import platform
import sys

RUN = Path(__file__).resolve().parent
REFERENCE = Path("/tmp/avat3r_three_20261105")
RUNTIME = REFERENCE / "runtime"
DATA = Path("/root/autodl-tmp/experiment_data")
BASELINE = Path("/root/autodl-tmp/code/baseline")
SPLITS = (("validation", 1400, 37), ("development_test", 1800, 101))
WIDTH, HEIGHT = 1280, 720

parser = argparse.ArgumentParser()
parser.add_argument("suffix", choices=["0710", "0714", "0716"])
args = parser.parse_args()
camera = f"2201{args.suffix}"
folder = RUN / args.suffix
folder.mkdir(exist_ok=True)
checkpoint = DATA / "models" / f"avatarrex_{camera}_20k" / "chkpnt120000.pth"
dataset = DATA / "datasets" / f"avatarrex_zzr_{args.suffix}"
reference_subject = args.suffix == "0710"
if reference_subject:
    student_path = REFERENCE / "zzr_training/wide128_fullrange/final_student.pt"
    asset_folder = REFERENCE / "results/zzr"
else:
    student_path = folder / "wide128_fullrange/final_student.pt"
    asset_folder = folder

sys.path.insert(0, str(RUNTIME))
import v2_reference as e
from baseline_alignment import Alignment
from shared_setup import install_shared

torch, np, core, network, cv2 = e.torch, e.np, e.core, e.network, e.cv2
torch.set_num_threads(4)
print("LOAD_ASSETS", camera, flush=True)
asset = core.RealAssetProvider(RUNTIME).load(checkpoint, "cuda")
asset.pop("optimizer_states", None)
asset.pop("scheduler_states", None)
assert asset["iteration"] == 120000 and len(asset["_xyz"]) == 20000
saved = torch.load(student_path, map_location="cuda", weights_only=True)
assert saved["asset_sha256"] == asset["asset_sha256"]
assert saved["profile"] == "medium_a128"
network.PROFILES[saved["profile"]] = ([63, 192, 128], 128)
student = network.Student(300, saved["profile"], 30, saved["state"]["part_ids"]).cuda()
student.load_state_dict(saved["state"])
student.eval()
student.threshold = saved["training"]["thresholds"]["deployed"]
student_asset = dict(asset)
e.recenter(student_asset, saved["offline_recenter_coeff"], student)
e.install_packed_components(student)
identity = student.identity()
student.identity = lambda: identity
front = e.Front(student_asset, student)

with np.load(dataset / "smpl_params.npz") as sm:
    pose = np.concatenate([sm["global_orient"], sm["body_pose"], np.zeros((len(sm["body_pose"]), 9)),
                           sm["left_hand_pose"], sm["right_hand_pose"]], axis=1)
    raw = dict(pose=pose[:1901].astype("float32"),
               Rh=np.repeat(np.eye(3, dtype="float32")[None], 1901, axis=0),
               Th=sm["transl"][:1901].astype("float32"))
sequence = {key: torch.tensor(value, device="cuda") for key, value in raw.items()}

print("SHARED384", camera, flush=True)
install_shared(core, asset, asset_folder)
e.install(e.temporal, fit_k=4, ridge=0.0005)
e.packed_temporal.install(e.temporal)
bank_path = asset_folder / "Full_K4_shared384_bank8.pt.gz"
if bank_path.exists():
    bank = torch.load(io.BytesIO(gzip.decompress(bank_path.read_bytes())), map_location="cuda", weights_only=True)
else:
    assert not reference_subject
    print("FIT_BANK", camera, "0..1399", flush=True)
    front.offline_teacher = core.Frontend(asset)
    bank = e.temporal.fit_residual(front, {key: value[:1400] for key, value in sequence.items()}, 8)
    del front.offline_teacher
    temp = bank_path.with_suffix(".tmp")
    with gzip.open(temp, "wb") as file:
        torch.save(e.pack(bank), file)
    temp.replace(bank_path)
assert bank["frontend_identity"] == identity and bank["fit_frames"] == 1400
assert bank["residual_bits"] == 8 and bank["cache_precision"] == "FP32"
e.packed_temporal.prepare(front, bank)

def quantize(x, bits, scale, offset=0, signed=True):
    low, high = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
    return torch.round((x - offset) / scale).clamp(low, high).to(torch.int32), 0

e.temporal.quantize = quantize
alignment = Alignment(core, e.temporal, front.inner, sequence, raw)

# Expose the RGB images from the same P12 implementation used for the 0710 comparison.
if not reference_subject:
    # Match the trainer's CUDA build flags so the gsplat cache can be shared.
    os.environ.setdefault("TORCH_CUDA_ARCH_LIST", "8.9+PTX")
import raster_three
source = inspect.getsource(raster_three.measure)
source = source[:source.index("    return dict(variants=")] + "    return images['combined'], images['base']\n"
render_env = dict(raster_three.__dict__)
exec(compile(source, "full_p12_rgb", "exec"), render_env)
render_ours = render_env["measure"]

for name in ("scene", "scene.mlp", "scene.gaussian_model"):
    sys.modules.pop(name, None)
sys.path.insert(0, str(BASELINE))
from utils.smpl_utils import init_smpl_pose
from scene.gaussian_model import GaussianModel

init_smpl_pose()
native = GaussianModel()
native.restore(torch.load(checkpoint, weights_only=False))
native.is_test = False
assert native.sh_degree == 0 and len(native._xyz) == 20000

calibration_file = dataset / "calibration_full.json"
cal = json.loads(calibration_file.read_text())[camera]
original_k = np.asarray(cal["K"], dtype="float32").reshape(3, 3)
distortion = np.asarray(cal["distCoeff"], dtype="float32")
original_w, original_h = map(int, cal["imgSize"])
k = original_k.copy()
k[0] *= WIDTH / original_w
k[1] *= HEIGHT / original_h
view = np.eye(4, dtype="float32")
view[:3, :3] = np.asarray(cal["R"]).reshape(3, 3)
view[:3, 3] = np.asarray(cal["T"]).reshape(3)
vp, kp = (torch.tensor(matrix, device="cuda")[None] for matrix in (view, k))
background = torch.ones(1, 3, device="cuda")
native_camera = dict(w2c=vp[0], K=kp[0], width=WIDTH, height=HEIGHT)
hashes = {}

def target_rgb(frame):
    image_path = dataset / camera / f"{frame:08d}.jpg"
    mask_path = image_path.parent / "mask" / "pha" / image_path.name
    image = cv2.imread(str(image_path))
    mask = cv2.imread(str(mask_path), cv2.IMREAD_GRAYSCALE)
    assert image is not None and mask is not None
    assert image.shape[:2] == mask.shape == (original_h, original_w)
    hashes[str(frame)] = {str(path): core.file_hash(path) for path in (image_path, mask_path)}
    image = cv2.cvtColor(image, cv2.COLOR_BGR2RGB)
    if np.abs(distortion).sum() >= 1e-4:
        image = cv2.undistort(image, original_k, distortion)
        mask = cv2.undistort(mask, original_k, distortion)
    image = image.astype("float32") / 255
    image[mask <= 128] = 1
    return torch.tensor(cv2.resize(image, (WIDTH, HEIGHT), interpolation=cv2.INTER_AREA), device="cuda")

rows = []
with torch.inference_mode():
    for split, start, count in SPLITS:
        alignment.reset()
        window = {key: value[start:start + count] for key, value in alignment.cpu_sequence.items()}
        engine = e.temporal.Temporal(front, window, bank, 4, lookahead=3)
        for offset in range(count):
            frame = start + offset
            state = engine.step(offset)
            target = target_rgb(frame)
            native.smpl_poses = torch.as_tensor(raw["pose"][frame])
            native.Rh = torch.as_tensor(raw["Rh"][frame])
            native.Th = torch.as_tensor(raw["Th"][frame])
            baseline = native.render(native_camera, background=background[0])[0].clamp(0, 1)
            ours, _ = render_ours(e, state, vp, kp, background, WIDTH, HEIGHT, paired=True, quality=True)
            row = dict(camera=camera, split=split, frame=frame)
            for label, image in (("baseline", baseline), ("ours", ours)):
                assert image.shape == target.shape and torch.isfinite(image).all()
                mse = float((image.double() - target.double()).square().mean())
                row[f"{label}_mse"] = mse
                row[f"{label}_psnr"] = -10 * np.log10(max(mse, 1e-30))
            row["drop_db"] = row["baseline_psnr"] - row["ours_psnr"]
            rows.append(row)
            if offset in (0, 50, 100):
                for label, image in (("gt", target), ("baseline", baseline), ("ours", ours)):
                    pixels = (image.cpu().numpy() * 255).round().astype("uint8")
                    assert cv2.imwrite(str(folder / f"{frame}_{label}.png"), cv2.cvtColor(pixels, cv2.COLOR_RGB2BGR))
            if offset % 25 == 0:
                print("PSNR", camera, frame, row["baseline_psnr"], row["ours_psnr"], flush=True)
        assert engine.predicted == count - (count + 3) // 4

result = dict(camera=camera, resolution=[WIDTH, HEIGHT], native_resolution=[original_w, original_h],
              gaussians=len(asset["_xyz"]), iteration=asset["iteration"], rows=rows, gt_sha256=hashes,
              checkpoint_sha256=asset["asset_sha256"], student_sha256=core.file_hash(student_path),
              shared384_sha256=core.file_hash(asset_folder / "shared384.pt"), bank_sha256=core.file_hash(bank_path),
              calibration_sha256=core.file_hash(calibration_file), poses_sha256=core.file_hash(dataset / "smpl_params.npz"),
              student_protocol=saved["training"]["protocol"], threshold=student.threshold,
              configuration=dict(baseline="native Dense55 FP32 gsplat", ours="a128 gate K4 shared384 INT8 FP32-cache P12 T3_Q500 Tstop0.001 COMMIT_STOP0"),
              environment=dict(hostname=platform.node(), torch=str(torch.__version__), gsplat=e.gsplat.__version__, gpu=torch.cuda.get_device_name()),
              source_sha256={str(path): core.file_hash(path) for path in [
                  Path(__file__), RUNTIME / "core.py", RUNTIME / "raster_three.py", RUNTIME / "raster_three.cu",
                  RUNTIME / "temporal.py", RUNTIME / "dual_precision_v11.py", RUNTIME / "packed_temporal.py",
                  RUNTIME / "baseline_alignment.py", RUNTIME / "shared_setup.py", RUNTIME / "packed_components.py",
                  RUNTIME / "rtl_gate.py", RUNTIME / "rtl_kernel.py", BASELINE / "scene/gaussian_model.py"]})
with (folder / "per_frame.csv").open("w", newline="") as file:
    writer = csv.DictWriter(file, fieldnames=rows[0])
    writer.writeheader()
    writer.writerows(rows)
e.dump(folder / "result.json", result)
test = [row for row in rows if row["split"] == "development_test"]
print("EVAL_DONE", camera, {key: float(np.mean([r[key] for r in test])) for key in ("baseline_psnr", "ours_psnr", "drop_db")}, flush=True)
