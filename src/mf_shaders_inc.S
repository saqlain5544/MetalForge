.section __TEXT,__const
.globl _mf_metal_shaders_start, _mf_metal_shaders_end
.p2align 4
_mf_metal_shaders_start:
.incbin "src/mf_shaders.metal"
_mf_metal_shaders_end:
