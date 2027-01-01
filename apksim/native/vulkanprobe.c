// Whether a Vulkan library draws on this Mac's GPU without a window, for docs/internals/rendering.md "Vulkan for the ART engine". Not
// part of any build: scripts/art-vulkan-probe.sh compiles and runs it. It loads one library (MoltenVK, say) directly, lists its
// devices, clears an image to blue, draws a green triangle over its lower left half, reads the pixels back, and times 200 such frames.
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan_core.h>
#include "vert.h"
#include "frag.h"
enum { W = 822, H = 1782 };
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
#define OK(x) do { VkResult r_ = (x); if (r_) { printf("failed: %s = %d\n", #x, r_); return 1; } } while (0)
static PFN_vkGetInstanceProcAddr get;
#define FN(n) PFN_##n n = (PFN_##n)get(inst, #n); if (!n) { printf("no %s\n", #n); return 1; }

static uint32_t memory(const VkPhysicalDeviceMemoryProperties *p, uint32_t bits, VkFlags want) {
  for (uint32_t i = 0; i < p->memoryTypeCount; i++) if ((bits >> i & 1) && (p->memoryTypes[i].propertyFlags & want) == want) return i;
  return 0;
}

int main(int argc, char **argv) {
  double t0 = now();
  void *lib = dlopen(argv[1], RTLD_NOW);
  if (!lib) { printf("%s\n", dlerror()); return 1; }
  get = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
  if (!get) get = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vk_icdGetInstanceProcAddr");
  VkInstance inst = 0;
  PFN_vkCreateInstance create = (PFN_vkCreateInstance)get(0, "vkCreateInstance");
  VkApplicationInfo app = {VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = VK_API_VERSION_1_1};
  OK(create(&(VkInstanceCreateInfo){VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app}, 0, &inst));
  FN(vkEnumeratePhysicalDevices) FN(vkGetPhysicalDeviceProperties) FN(vkGetPhysicalDeviceMemoryProperties) FN(vkEnumerateDeviceExtensionProperties)
  FN(vkGetPhysicalDeviceFeatures) FN(vkCreateDevice) FN(vkGetDeviceQueue) FN(vkCreateImage) FN(vkGetImageMemoryRequirements) FN(vkAllocateMemory)
  FN(vkBindImageMemory) FN(vkCreateImageView) FN(vkCreateRenderPass) FN(vkCreateFramebuffer) FN(vkCreateShaderModule) FN(vkCreatePipelineLayout)
  FN(vkCreateGraphicsPipelines) FN(vkCreateBuffer) FN(vkGetBufferMemoryRequirements) FN(vkBindBufferMemory) FN(vkMapMemory) FN(vkCreateCommandPool)
  FN(vkAllocateCommandBuffers) FN(vkBeginCommandBuffer) FN(vkCmdBeginRenderPass) FN(vkCmdBindPipeline) FN(vkCmdDraw) FN(vkCmdEndRenderPass)
  FN(vkCmdCopyImageToBuffer) FN(vkEndCommandBuffer) FN(vkQueueSubmit) FN(vkQueueWaitIdle)
  VkPhysicalDevice all[8]; uint32_t n = 8;
  OK(vkEnumeratePhysicalDevices(inst, &n, all));
  if (!n) { printf("no device\n"); return 1; }
  VkPhysicalDevice gpu = all[0];
  VkPhysicalDeviceProperties props; vkGetPhysicalDeviceProperties(gpu, &props);
  VkPhysicalDeviceFeatures f; vkGetPhysicalDeviceFeatures(gpu, &f);
  uint32_t extensions = 0; vkEnumerateDeviceExtensionProperties(gpu, 0, &extensions, 0);
  static const char *type[] = {"other", "integrated GPU", "discrete GPU", "virtual GPU", "CPU"};
  printf("%s (%s), Vulkan %u.%u.%u, %u device extensions\n", props.deviceName, type[props.deviceType], VK_VERSION_MAJOR(props.apiVersion),
      VK_VERSION_MINOR(props.apiVersion), VK_VERSION_PATCH(props.apiVersion), extensions);
  printf("geometryShader %d, tessellationShader %d, wideLines %d, ETC2 %d, ASTC %d, robustBufferAccess %d\n", f.geometryShader, f.tessellationShader,
      f.wideLines, f.textureCompressionETC2, f.textureCompressionASTC_LDR, f.robustBufferAccess);
  float one = 1;
  VkDeviceQueueCreateInfo q = {VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueCount = 1, .pQueuePriorities = &one};
  VkDevice dev; VkQueue queue;
  OK(vkCreateDevice(gpu, &(VkDeviceCreateInfo){VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .queueCreateInfoCount = 1, .pQueueCreateInfos = &q}, 0, &dev));
  vkGetDeviceQueue(dev, 0, 0, &queue);
  VkPhysicalDeviceMemoryProperties mem; vkGetPhysicalDeviceMemoryProperties(gpu, &mem);
  VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
  VkImage image; VkMemoryRequirements need; VkDeviceMemory m1, m2;
  OK(vkCreateImage(dev, &(VkImageCreateInfo){VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D, .format = format, .extent = {W, H, 1},
      .mipLevels = 1, .arrayLayers = 1, .samples = 1, .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT}, 0, &image));
  vkGetImageMemoryRequirements(dev, image, &need);
  OK(vkAllocateMemory(dev, &(VkMemoryAllocateInfo){VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = need.size,
      .memoryTypeIndex = memory(&mem, need.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)}, 0, &m1));
  OK(vkBindImageMemory(dev, image, m1, 0));
  VkImageSubresourceRange range = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
  VkImageView view;
  OK(vkCreateImageView(dev, &(VkImageViewCreateInfo){VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = image, .viewType = VK_IMAGE_VIEW_TYPE_2D,
      .format = format, .subresourceRange = range}, 0, &view));
  VkAttachmentDescription color = {0, format, 1, VK_ATTACHMENT_LOAD_OP_CLEAR, VK_ATTACHMENT_STORE_OP_STORE, VK_ATTACHMENT_LOAD_OP_DONT_CARE,
      VK_ATTACHMENT_STORE_OP_DONT_CARE, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL};
  VkAttachmentReference ref = {0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
  VkSubpassDescription sub = {.colorAttachmentCount = 1, .pColorAttachments = &ref};
  VkRenderPass pass; VkFramebuffer fb;
  OK(vkCreateRenderPass(dev, &(VkRenderPassCreateInfo){VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, .attachmentCount = 1, .pAttachments = &color,
      .subpassCount = 1, .pSubpasses = &sub}, 0, &pass));
  OK(vkCreateFramebuffer(dev, &(VkFramebufferCreateInfo){VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, .renderPass = pass, .attachmentCount = 1,
      .pAttachments = &view, .width = W, .height = H, .layers = 1}, 0, &fb));
  VkShaderModule vs, fs; VkPipelineLayout layout; VkPipeline pipe;
  OK(vkCreateShaderModule(dev, &(VkShaderModuleCreateInfo){VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = sizeof vert, .pCode = vert}, 0, &vs));
  OK(vkCreateShaderModule(dev, &(VkShaderModuleCreateInfo){VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = sizeof frag, .pCode = frag}, 0, &fs));
  OK(vkCreatePipelineLayout(dev, &(VkPipelineLayoutCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO}, 0, &layout));
  VkPipelineShaderStageCreateInfo stages[] = {
      {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = vs, .pName = "main"},
      {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = fs, .pName = "main"}};
  VkViewport port = {0, 0, W, H, 0, 1}; VkRect2D box = {{0, 0}, {W, H}};
  VkPipelineColorBlendAttachmentState blend = {.colorWriteMask = 15};
  OK(vkCreateGraphicsPipelines(dev, 0, 1, &(VkGraphicsPipelineCreateInfo){VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, .stageCount = 2, .pStages = stages,
      .pVertexInputState = &(VkPipelineVertexInputStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO},
      .pInputAssemblyState = &(VkPipelineInputAssemblyStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST},
      .pViewportState = &(VkPipelineViewportStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .pViewports = &port, .scissorCount = 1, .pScissors = &box},
      .pRasterizationState = &(VkPipelineRasterizationStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, .lineWidth = 1},
      .pMultisampleState = &(VkPipelineMultisampleStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = 1},
      .pColorBlendState = &(VkPipelineColorBlendStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, .attachmentCount = 1, .pAttachments = &blend},
      .layout = layout, .renderPass = pass}, 0, &pipe));
  VkBuffer buffer; unsigned char *px;
  OK(vkCreateBuffer(dev, &(VkBufferCreateInfo){VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = W * H * 4, .usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT}, 0, &buffer));
  vkGetBufferMemoryRequirements(dev, buffer, &need);
  OK(vkAllocateMemory(dev, &(VkMemoryAllocateInfo){VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = need.size,
      .memoryTypeIndex = memory(&mem, need.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT)}, 0, &m2));
  OK(vkBindBufferMemory(dev, buffer, m2, 0));
  OK(vkMapMemory(dev, m2, 0, VK_WHOLE_SIZE, 0, (void **)&px));
  VkCommandPool pool; VkCommandBuffer cmd;
  OK(vkCreateCommandPool(dev, &(VkCommandPoolCreateInfo){VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT}, 0, &pool));
  OK(vkAllocateCommandBuffers(dev, &(VkCommandBufferAllocateInfo){VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = pool, .commandBufferCount = 1}, &cmd));
  double ready = now(), first = 0;
  enum { FRAMES = 200 };
  for (int i = 0; i < FRAMES; i++) {
    VkClearValue clear = {.color = {.float32 = {0, 0, 1, 1}}};
    OK(vkBeginCommandBuffer(cmd, &(VkCommandBufferBeginInfo){VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}));
    vkCmdBeginRenderPass(cmd, &(VkRenderPassBeginInfo){VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, .renderPass = pass, .framebuffer = fb, .renderArea = box,
        .clearValueCount = 1, .pClearValues = &clear}, VK_SUBPASS_CONTENTS_INLINE);
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipe);
    vkCmdDraw(cmd, 3, 1, 0, 0);
    vkCmdEndRenderPass(cmd);
    VkBufferImageCopy copy = {.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, .imageExtent = {W, H, 1}};
    vkCmdCopyImageToBuffer(cmd, image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer, 1, &copy);
    OK(vkEndCommandBuffer(cmd));
    OK(vkQueueSubmit(queue, 1, &(VkSubmitInfo){VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &cmd}, 0));
    OK(vkQueueWaitIdle(queue));
    if (!i) first = now();
  }
  double end = now();
  unsigned char *in = px + 4 * ((H - 9) * W + 9), *out = px + 4 * (9 * W + W - 9);
  printf("ready in %.0f ms, first frame %.1f ms, then %.2f ms a frame with its copy to memory (%dx%d)\n", ready - t0, first - ready, (end - first) / (FRAMES - 1), W, H);
  printf("inside the triangle %02x%02x%02x%02x, outside %02x%02x%02x%02x\n", in[0], in[1], in[2], in[3], out[0], out[1], out[2], out[3]);
  int right = !memcmp(in, "\0\377\0\377", 4) && !memcmp(out, "\0\0\377\377", 4);
  printf(right ? "pixels right\n" : "pixels WRONG\n");
  return !right;
}
