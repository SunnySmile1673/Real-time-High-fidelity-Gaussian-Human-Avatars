import torch


def knn_points(p1, p2, K=1, return_nn=False):
    """Minimal local fallback for pytorch3d.ops.knn_points.

    Supports the subset of behavior this repository uses:
    batched point clouds shaped [B, N, C] and [B, M, C], squared
    distances, and neighbor indices. When requested, neighbor points
    are also returned.
    """
    if p1.ndim != 3 or p2.ndim != 3:
        raise ValueError("knn_points expects p1 and p2 with shape [B, N, C] and [B, M, C]")
    if p1.shape[0] != p2.shape[0] or p1.shape[2] != p2.shape[2]:
        raise ValueError("knn_points expects matching batch size and feature dimension")
    if K <= 0:
        raise ValueError("K must be positive")

    dists = torch.cdist(p1, p2, p=2) ** 2
    dists_k, idxs = torch.topk(dists, k=K, dim=-1, largest=False, sorted=True)

    if not return_nn:
        return dists_k, idxs, None

    nn = torch.gather(
        p2[:, None].expand(-1, p1.shape[1], -1, -1),
        2,
        idxs[..., None].expand(-1, -1, -1, p2.shape[-1]),
    )
    return dists_k, idxs, nn
