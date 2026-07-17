# Phase A: Dense Stage 5 Basis Size

| name | shape | dtype | numel | mb |
| --- | --- | --- | --- | --- |
| dxyz_bs | [10000, 15, 3] | torch.float32 | 450000 | 1.717 |
| sh0_bs | [20000, 15, 1, 3] | torch.float32 | 900000 | 3.433 |
| shN_bs | [20000, 15, 3, 3] | torch.float32 | 2700000 | 10.300 |
| scaling_bs | [20000, 15, 3] | torch.float32 | 900000 | 3.433 |
| rotation_bs | [20000, 15, 4] | torch.float32 | 1200000 | 4.578 |
| opacity_bs | [20000, 15] | torch.float32 | 300000 | 1.144 |
