const vk = @import("vulkan");
const vma = @import("vma");

pub const Image = struct {
    handle: vk.Image,
    view: vk.ImageView,
    allocation: vma.Allocation,
    extent: vk.Extent3D,
    format: vk.Format,
};
