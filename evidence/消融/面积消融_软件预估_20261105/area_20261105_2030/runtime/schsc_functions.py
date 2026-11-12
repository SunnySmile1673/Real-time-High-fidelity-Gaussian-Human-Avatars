import torch
def normalize_weights(w: torch.Tensor) -> torch.Tensor:
    w = torch.clamp(w.float(), min=0)
    return w / torch.clamp(w.sum(1, keepdim=True), min=1e-12)

def make_topk(w: torch.Tensor, k: int=4):
    (val, idx) = torch.topk(normalize_weights(w), k=k, dim=1, largest=True, sorted=True)
    val = val / torch.clamp(val.sum(1, keepdim=True), min=1e-12)
    dense = torch.zeros_like(w, dtype=torch.float32).scatter_(1, idx, val)
    return (idx.to(torch.long), val, dense)

def quantize_simplex(x: torch.Tensor, bits: int) -> torch.Tensor:
    levels = float((1 << bits) - 1)
    q = torch.round(torch.clamp(x, min=0) * levels) / levels
    zero = q.sum(1, keepdim=True) <= 0
    if zero.any():
        q[zero.squeeze(1), 0] = 1.0
    return q / torch.clamp(q.sum(1, keepdim=True), min=1e-12)

@torch.no_grad()
def fit_sparse_codebook(x: torch.Tensor, m: int, bits: int, iterations: int, seed: int, topk: int):
    """Lloyd k-means whose centroids are projected to Top-k and quantized."""
    (n, d) = x.shape
    gen = torch.Generator(device=x.device)
    gen.manual_seed(seed + m)
    centers = x[torch.randperm(n, generator=gen, device=x.device)[:m]].clone()
    labels = torch.zeros(n, dtype=torch.long, device=x.device)
    for it in range(iterations):
        chunks = []
        for start in range(0, n, 8192):
            chunks.append(torch.cdist(x[start:start + 8192], centers).argmin(1))
        new_labels = torch.cat(chunks)
        sums = torch.zeros((m, d), device=x.device, dtype=torch.float32)
        sums.index_add_(0, new_labels, x)
        counts = torch.bincount(new_labels, minlength=m).float()
        nonempty = counts > 0
        centers[nonempty] = sums[nonempty] / counts[nonempty, None]
        if (~nonempty).any():
            centers[~nonempty] = x[torch.randperm(n, generator=gen, device=x.device)[:int((~nonempty).sum())]]
        (cv, ci) = torch.topk(centers, k=topk, dim=1, sorted=True)
        cv = quantize_simplex(cv, bits)
        centers.zero_().scatter_(1, ci, cv)
        changed = int((new_labels != labels).sum()) if it else n
        labels = new_labels
        if it > 1 and changed == 0:
            break
    labels = torch.cat([torch.cdist(x[s:s + 8192], centers).argmin(1) for s in range(0, n, 8192)])
    (cv, ci) = torch.topk(centers, k=topk, dim=1, sorted=True)
    cv = quantize_simplex(cv, bits)
    centers.zero_().scatter_(1, ci, cv)
    return (labels, ci.long(), cv, centers, it + 1)