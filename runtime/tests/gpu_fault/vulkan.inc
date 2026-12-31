/* Typed Vulkan substitutes used only at the dynamic-loader boundary. */
static VkResult VKAPI_CALL fake_EnumerateInstanceVersion(uint32_t *version) {
    *version = state.loader_version;
    return tick("EnumerateInstanceVersion");
}
static VkResult VKAPI_CALL fake_EnumerateInstanceExtensionProperties(const char* pLayerName, uint32_t* pPropertyCount, VkExtensionProperties* pProperties) {
    (void)pLayerName; (void)pPropertyCount; (void)pProperties;
    VkResult r = tick("EnumerateInstanceExtensionProperties"); *pPropertyCount = 0; return r;
}
static VkResult VKAPI_CALL fake_CreateInstance(const VkInstanceCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkInstance* pInstance) {
    (void)pCreateInfo; (void)pAllocator; (void)pInstance;
    state.application_version = pCreateInfo->pApplicationInfo->apiVersion;
    VkResult r = tick("CreateInstance"); *pInstance = HANDLE(VkInstance, r == VK_SUCCESS ? acquired(INSTANCE, 0) : 0xdead); return r;
}
static void VKAPI_CALL fake_DestroyInstance(VkInstance instance, const VkAllocationCallbacks* pAllocator) {
    (void)instance; (void)pAllocator;
    released(ID(instance), INSTANCE);
}
static VkResult VKAPI_CALL fake_EnumeratePhysicalDevices(VkInstance instance, uint32_t* pPhysicalDeviceCount, VkPhysicalDevice* pPhysicalDevices) {
    (void)instance; (void)pPhysicalDeviceCount; (void)pPhysicalDevices;
    VkResult r = tick("EnumeratePhysicalDevices"); *pPhysicalDeviceCount = state.no_devices ? 0 : 1; if (pPhysicalDevices && *pPhysicalDeviceCount) pPhysicalDevices[0] = HANDLE(VkPhysicalDevice, 0x1000); return r;
}
static void VKAPI_CALL fake_GetPhysicalDeviceProperties(VkPhysicalDevice physicalDevice, VkPhysicalDeviceProperties* pProperties) {
    (void)physicalDevice; (void)pProperties;
    memset(pProperties, 0, sizeof(*pProperties)); pProperties->apiVersion = state.device_version ? state.device_version : VK_API_VERSION_1_1; pProperties->vendorID = 0x106b; pProperties->deviceType = state.unsuitable_device ? VK_PHYSICAL_DEVICE_TYPE_CPU : VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU; pProperties->limits.maxStorageBufferRange = state.storage_limit ? state.storage_limit : 1048576; pProperties->limits.minStorageBufferOffsetAlignment = state.descriptor_align; pProperties->limits.nonCoherentAtomSize = state.atom; pProperties->limits.maxComputeWorkGroupCount[0] = state.group_limit_x; pProperties->limits.maxComputeWorkGroupCount[1] = state.group_limit_y; pProperties->limits.maxComputeWorkGroupInvocations = state.max_local_width ? state.max_local_width : 64; pProperties->limits.maxComputeWorkGroupSize[0] = state.max_local_width ? state.max_local_width : 64;
}
static void VKAPI_CALL fake_GetPhysicalDeviceProperties2(VkPhysicalDevice physicalDevice, VkPhysicalDeviceProperties2 *properties) {
    REQUIRE(properties->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2);
    fake_GetPhysicalDeviceProperties(physicalDevice, &properties->properties);
    VkBaseOutStructure *extension = properties->pNext;
    if (extension && extension->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES) {
        VkPhysicalDeviceIDProperties *identity = properties->pNext;
        memset(identity->deviceUUID, 0x42, sizeof(identity->deviceUUID));
        return;
    }
    VkPhysicalDeviceFloatControlsProperties *controls = properties->pNext;
    REQUIRE(controls && controls->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FLOAT_CONTROLS_PROPERTIES);
    ++state.controls_queries;
    controls->denormBehaviorIndependence = state.denorm_independence;
    controls->roundingModeIndependence = state.rounding_independence;
    controls->shaderRoundingModeRTEFloat32 = state.rte;
    controls->shaderSignedZeroInfNanPreserveFloat32 = state.preserve_special;
    controls->shaderDenormPreserveFloat32 = state.preserve_denorm;
    controls->shaderRoundingModeRTEFloat64 = state.rte64;
    controls->shaderSignedZeroInfNanPreserveFloat64 = state.preserve_special64;
    controls->shaderDenormPreserveFloat64 = state.preserve_denorm64;
}
static void VKAPI_CALL fake_GetPhysicalDeviceFeatures2(VkPhysicalDevice physicalDevice, VkPhysicalDeviceFeatures2 *features) {
    (void)physicalDevice;
    REQUIRE(features->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2);
    features->features.shaderFloat64 = state.float64;
    features->features.shaderInt64 = state.int64;
    VkPhysicalDeviceShaderFloatControls2FeaturesKHR *controls = features->pNext;
    if (!controls) return;
    if (controls->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_FEATURES) {
        VkPhysicalDeviceTimelineSemaphoreFeatures *timeline = features->pNext;
        timeline->timelineSemaphore = VK_TRUE;
        controls = timeline->pNext;
        if (!controls) return;
    }
    REQUIRE(controls && controls->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT_CONTROLS_2_FEATURES_KHR);
    VkPhysicalDeviceShaderFmaFeaturesKHR *fma = controls->pNext;
    REQUIRE(fma && fma->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FMA_FEATURES_KHR);
    ++state.features_queries;
    controls->shaderFloatControls2 = state.controls2;
    fma->shaderFmaFloat32 = state.fma32;
    fma->shaderFmaFloat16 = fma->shaderFmaFloat64 = VK_TRUE;
}
static void VKAPI_CALL fake_GetPhysicalDeviceMemoryProperties(VkPhysicalDevice physicalDevice, VkPhysicalDeviceMemoryProperties* pMemoryProperties) {
    (void)physicalDevice; (void)pMemoryProperties;
    memset(pMemoryProperties, 0, sizeof(*pMemoryProperties)); pMemoryProperties->memoryTypeCount = 1; pMemoryProperties->memoryTypes[0].propertyFlags = state.no_host_memory ? 0 : VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT;
}
static void VKAPI_CALL fake_GetPhysicalDeviceQueueFamilyProperties(VkPhysicalDevice physicalDevice, uint32_t* pQueueFamilyPropertyCount, VkQueueFamilyProperties* pQueueFamilyProperties) {
    (void)physicalDevice; (void)pQueueFamilyPropertyCount; (void)pQueueFamilyProperties;
    *pQueueFamilyPropertyCount = 1; if (pQueueFamilyProperties) { memset(pQueueFamilyProperties, 0, sizeof(*pQueueFamilyProperties)); pQueueFamilyProperties->queueCount = state.no_queues ? 0 : 1; pQueueFamilyProperties->queueFlags = VK_QUEUE_COMPUTE_BIT; }
}
static VkResult VKAPI_CALL fake_EnumerateDeviceExtensionProperties(VkPhysicalDevice physicalDevice, const char* pLayerName, uint32_t* pPropertyCount, VkExtensionProperties* pProperties) {
    (void)physicalDevice; (void)pLayerName; (void)pPropertyCount; (void)pProperties;
    VkResult r = tick("EnumerateDeviceExtensionProperties");
    uint32_t count = 0;
    if (state.float_extension) {
        if (pProperties) strcpy(pProperties[count].extensionName, VK_KHR_SHADER_FLOAT_CONTROLS_EXTENSION_NAME);
        ++count;
    }
    if (state.metal_extension) {
        if (pProperties) strcpy(pProperties[count].extensionName, VK_EXT_METAL_OBJECTS_EXTENSION_NAME);
        ++count;
    }
    if (state.subset_extension) {
        if (pProperties) strcpy(pProperties[count].extensionName, "VK_KHR_portability_subset");
        ++count;
    }
    if (state.controls2_extension) {
        if (pProperties) strcpy(pProperties[count].extensionName, VK_KHR_SHADER_FLOAT_CONTROLS_2_EXTENSION_NAME);
        ++count;
    }
    if (state.fma_extension) {
        if (pProperties) strcpy(pProperties[count].extensionName, VK_KHR_SHADER_FMA_EXTENSION_NAME);
        ++count;
    }
    *pPropertyCount = count;
    return r;
}
static VkResult VKAPI_CALL fake_CreateDevice(VkPhysicalDevice physicalDevice, const VkDeviceCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkDevice* pDevice) {
    (void)physicalDevice; (void)pCreateInfo; (void)pAllocator; (void)pDevice;
    for (uint32_t i = 0; i < pCreateInfo->enabledExtensionCount; ++i) {
        const char *name = pCreateInfo->ppEnabledExtensionNames[i];
        if (!strcmp(name, VK_KHR_SHADER_FLOAT_CONTROLS_EXTENSION_NAME)) ++state.enabled_float_extension;
        else if (!strcmp(name, "VK_KHR_portability_subset")) ++state.enabled_subset;
        else if (!strcmp(name, VK_KHR_SHADER_FLOAT_CONTROLS_2_EXTENSION_NAME)) ++state.enabled_controls2;
        else if (!strcmp(name, VK_KHR_SHADER_FMA_EXTENSION_NAME)) ++state.enabled_fma;
        else if (!strcmp(name, VK_EXT_METAL_OBJECTS_EXTENSION_NAME)) ++state.enabled_metal;
        else REQUIRE(0);
    }
    if (pCreateInfo->pEnabledFeatures) {
        state.enabled_float64 = pCreateInfo->pEnabledFeatures->shaderFloat64;
        state.enabled_int64 = pCreateInfo->pEnabledFeatures->shaderInt64;
        REQUIRE(!state.enabled_float64 || state.float64);
        REQUIRE(!state.enabled_int64 || state.int64);
    }
    const VkPhysicalDeviceShaderFloatControls2FeaturesKHR *controls = pCreateInfo->pNext;
    if (state.enabled_metal) {
        const VkPhysicalDeviceTimelineSemaphoreFeatures *timeline = pCreateInfo->pNext;
        REQUIRE(timeline && timeline->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_FEATURES && timeline->timelineSemaphore);
        controls = timeline->pNext;
    }
    REQUIRE((controls != NULL) == (state.enabled_controls2 && state.enabled_fma));
    if (controls) {
        REQUIRE(controls->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT_CONTROLS_2_FEATURES_KHR);
        REQUIRE(controls->shaderFloatControls2);
        const VkPhysicalDeviceShaderFmaFeaturesKHR *fma = controls->pNext;
        REQUIRE(fma && fma->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FMA_FEATURES_KHR);
        REQUIRE(fma->shaderFmaFloat32 && !fma->shaderFmaFloat16 && !fma->shaderFmaFloat64);
    }
    VkResult r = tick("CreateDevice"); *pDevice = HANDLE(VkDevice, r == VK_SUCCESS ? acquired(DEVICE, 0) : 0xdead); return r;
}
static void VKAPI_CALL fake_DestroyDevice(VkDevice device, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)pAllocator;
    released(ID(device), DEVICE);
}
static void VKAPI_CALL fake_GetDeviceQueue(VkDevice device, uint32_t queueFamilyIndex, uint32_t queueIndex, VkQueue* pQueue) {
    (void)device; (void)queueFamilyIndex; (void)queueIndex; (void)pQueue;
    *pQueue = HANDLE(VkQueue, 0x2000);
}
static VkResult VKAPI_CALL fake_CreateBuffer(VkDevice device, const VkBufferCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkBuffer* pBuffer) {
    (void)device; (void)pCreateInfo; (void)pAllocator; (void)pBuffer;
    VkResult r = tick("CreateBuffer"); *pBuffer = HANDLE(VkBuffer, r == VK_SUCCESS ? acquired(BUFFER, 0) : 0xdead); if (r == VK_SUCCESS) { state.objects[ID(*pBuffer)].size = pCreateInfo->size; state.objects[ID(*pBuffer)].usage = pCreateInfo->usage; } return r;
}
static void VKAPI_CALL fake_DestroyBuffer(VkDevice device, VkBuffer buffer, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)buffer; (void)pAllocator;
    released(ID(buffer), BUFFER);
}
static void VKAPI_CALL fake_GetBufferMemoryRequirements(VkDevice device, VkBuffer buffer, VkMemoryRequirements* pMemoryRequirements) {
    (void)device; (void)buffer; (void)pMemoryRequirements;
    memset(pMemoryRequirements, 0, sizeof(*pMemoryRequirements)); VkDeviceSize size = state.objects[ID(buffer)].size; VkDeviceSize round = state.requirement_round; pMemoryRequirements->size = ((size + round - 1) / round) * round + state.requirement_extra; state.objects[ID(buffer)].requirements = pMemoryRequirements->size; pMemoryRequirements->alignment = 4; pMemoryRequirements->memoryTypeBits = 1;
}
static VkResult VKAPI_CALL fake_AllocateMemory(VkDevice device, const VkMemoryAllocateInfo* pAllocateInfo, const VkAllocationCallbacks* pAllocator, VkDeviceMemory* pMemory) {
    (void)device; (void)pAllocateInfo; (void)pAllocator; (void)pMemory;
    ++state.memory_calls; VkResult r = tick("AllocateMemory"); *pMemory = HANDLE(VkDeviceMemory, r == VK_SUCCESS ? acquired(MEMORY, 0) : 0xdead); if (r == VK_SUCCESS) { struct object *m = &state.objects[ID(*pMemory)]; m->size = pAllocateInfo->allocationSize; m->bytes = calloc(1, (size_t)m->size); REQUIRE(m->bytes != NULL); } return r;
}
static void VKAPI_CALL fake_FreeMemory(VkDevice device, VkDeviceMemory memory, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)memory; (void)pAllocator;
    released(ID(memory), MEMORY);
}
static VkResult VKAPI_CALL fake_BindBufferMemory(VkDevice device, VkBuffer buffer, VkDeviceMemory memory, VkDeviceSize memoryOffset) {
    (void)device;
    VkResult r = tick("BindBufferMemory");
    if (r != VK_SUCCESS) return r;
    lock_state();
    REQUIRE(memoryOffset == 0);
    REQUIRE(state.objects[ID(memory)].size >= state.objects[ID(buffer)].requirements);
    state.objects[ID(buffer)].bound = ID(memory);
    unlock_state();
    return r;
}
static VkResult VKAPI_CALL fake_MapMemory(VkDevice device, VkDeviceMemory memory, VkDeviceSize offset, VkDeviceSize size, VkMemoryMapFlags flags, void** ppData) {
    (void)device; (void)memory; (void)offset; (void)size; (void)flags; (void)ppData;
    VkResult r = tick("MapMemory"); if (r == VK_SUCCESS) { state.objects[ID(memory)].mapped = 1; *ppData = state.objects[ID(memory)].bytes; } else *ppData = (void *)(uintptr_t)0xdead; return r;
}
static void VKAPI_CALL fake_UnmapMemory(VkDevice device, VkDeviceMemory memory) {
    (void)device; (void)memory;
    lock_state(); REQUIRE(state.objects[ID(memory)].alive && state.objects[ID(memory)].mapped); state.objects[ID(memory)].mapped = 0; unlock_state();
}
static VkResult VKAPI_CALL fake_FlushMappedMemoryRanges(VkDevice device, uint32_t memoryRangeCount, const VkMappedMemoryRange* pMemoryRanges) {
    (void)device;
    REQUIRE(memoryRangeCount == 1); const VkMappedMemoryRange *range = pMemoryRanges; VkDeviceSize size = state.objects[ID(range->memory)].size; REQUIRE(range->offset <= size); if (range->size != VK_WHOLE_SIZE) { REQUIRE(range->size <= size - range->offset); REQUIRE(range->offset % state.atom == 0); REQUIRE(range->size % state.atom == 0 || range->offset + range->size == size); }
    REQUIRE(state.objects[ID(pMemoryRanges[0].memory)].mapped);
    state.last_flush = pMemoryRanges[0]; return host_range("FlushMappedMemoryRanges");
}
static VkResult VKAPI_CALL fake_InvalidateMappedMemoryRanges(VkDevice device, uint32_t memoryRangeCount, const VkMappedMemoryRange* pMemoryRanges) {
    (void)device;
    REQUIRE(memoryRangeCount >= 1 && memoryRangeCount <= 2);
    for (uint32_t i = 0; i < memoryRangeCount; ++i) {
        const VkMappedMemoryRange *range = &pMemoryRanges[i];
        const VkDeviceSize size = state.objects[ID(range->memory)].size;
        REQUIRE(state.objects[ID(range->memory)].mapped && range->offset <= size);
        if (range->size != VK_WHOLE_SIZE) {
            REQUIRE(range->size <= size - range->offset);
            REQUIRE(range->offset % state.atom == 0);
            REQUIRE(range->size % state.atom == 0 || range->offset + range->size == size);
        }
    }
    lock_state();
    if (memoryRangeCount == 1 && pMemoryRanges[0].size == state.atom)
        state.plan_clock += state.matrix_observation_ns;
    state.last_invalidate = pMemoryRanges[0];
    unlock_state();
    return host_range("InvalidateMappedMemoryRanges");
}
static VkResult VKAPI_CALL fake_CreateShaderModule(VkDevice device, const VkShaderModuleCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkShaderModule* pShaderModule) {
    (void)device; (void)pCreateInfo; (void)pAllocator; (void)pShaderModule;
    REQUIRE(pCreateInfo->codeSize >= 5 * sizeof(uint32_t));
    state.shader_bound = pCreateInfo->pCode[3]; state.shader_bytes = pCreateInfo->codeSize;
    VkResult r = tick("CreateShaderModule"); *pShaderModule = HANDLE(VkShaderModule, r == VK_SUCCESS ? acquired(SHADER, 0) : 0xdead); return r;
}
static void VKAPI_CALL fake_DestroyShaderModule(VkDevice device, VkShaderModule shaderModule, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)shaderModule; (void)pAllocator;
    released(ID(shaderModule), SHADER);
}
static VkResult VKAPI_CALL fake_CreateDescriptorSetLayout(VkDevice device, const VkDescriptorSetLayoutCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkDescriptorSetLayout* pSetLayout) {
    (void)device; (void)pCreateInfo; (void)pAllocator; (void)pSetLayout;
    REQUIRE(pCreateInfo->bindingCount == 3); VkResult r = tick("CreateDescriptorSetLayout"); *pSetLayout = HANDLE(VkDescriptorSetLayout, r == VK_SUCCESS ? acquired(SET_LAYOUT, 0) : 0xdead); return r;
}
static void VKAPI_CALL fake_DestroyDescriptorSetLayout(VkDevice device, VkDescriptorSetLayout descriptorSetLayout, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)descriptorSetLayout; (void)pAllocator;
    released(ID(descriptorSetLayout), SET_LAYOUT);
}
static VkResult VKAPI_CALL fake_CreatePipelineLayout(VkDevice device, const VkPipelineLayoutCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkPipelineLayout* pPipelineLayout) {
    (void)device; (void)pCreateInfo; (void)pAllocator; (void)pPipelineLayout;
    REQUIRE(pCreateInfo->pushConstantRangeCount == 1 && pCreateInfo->pPushConstantRanges[0].size == 32); VkResult r = tick("CreatePipelineLayout"); *pPipelineLayout = HANDLE(VkPipelineLayout, r == VK_SUCCESS ? acquired(PIPELINE_LAYOUT, 0) : 0xdead); return r;
}
static void VKAPI_CALL fake_DestroyPipelineLayout(VkDevice device, VkPipelineLayout pipelineLayout, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)pipelineLayout; (void)pAllocator;
    released(ID(pipelineLayout), PIPELINE_LAYOUT);
}
static VkResult VKAPI_CALL fake_CreateComputePipelines(VkDevice device, VkPipelineCache pipelineCache, uint32_t createInfoCount, const VkComputePipelineCreateInfo* pCreateInfos, const VkAllocationCallbacks* pAllocator, VkPipeline* pPipelines) {
    (void)device; (void)pipelineCache; (void)createInfoCount; (void)pCreateInfos; (void)pAllocator; (void)pPipelines;
    lock_state(); state.plan_clock += state.matrix_pipeline_ns; unlock_state();
    VkResult r = tick("CreateComputePipelines");
    REQUIRE(createInfoCount == 1);
    const char *entry = pCreateInfos->stage.pName;
    const size_t length = strlen(entry);
    unsigned width = 64;
    if (length >= 3 && strcmp(entry + length - 3, "_32") == 0) width = 32;
    if (length >= 4 && strcmp(entry + length - 4, "_128") == 0) width = 128;
    if (!strcmp(entry, "linea_matmul_tiled64")) width = 128;
    if (width == state.refused_width) {
        ++state.refused_width_attempts;
        r = VK_ERROR_OUT_OF_DEVICE_MEMORY;
    }
    *pPipelines = (r == VK_SUCCESS || state.partial_pipeline) ? HANDLE(VkPipeline, acquired(PIPELINE, 0)) : VK_NULL_HANDLE;
    if (*pPipelines) {
        struct object *pipeline = &state.objects[ID(*pPipelines)];
        pipeline->local_width = width;
        if (!strcmp(entry, "linea_matmul_tiled")) pipeline->matrix_cells_per_lane = 4;
        if (!strcmp(entry, "linea_matmul_tiled32")) pipeline->matrix_cells_per_lane = 16;
        if (!strcmp(entry, "linea_matmul_tiled64")) pipeline->matrix_cells_per_lane = 32;
    }
    return r;
}
static void VKAPI_CALL fake_DestroyPipeline(VkDevice device, VkPipeline pipeline, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)pipeline; (void)pAllocator;
    released(ID(pipeline), PIPELINE);
}
static VkResult VKAPI_CALL fake_CreateDescriptorPool(VkDevice device, const VkDescriptorPoolCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkDescriptorPool* pDescriptorPool) {
    (void)device; (void)pCreateInfo; (void)pAllocator; (void)pDescriptorPool;
    VkResult r = tick("CreateDescriptorPool"); *pDescriptorPool = HANDLE(VkDescriptorPool, r == VK_SUCCESS ? acquired(DESCRIPTOR_POOL, 0) : 0xdead); return r;
}
static void VKAPI_CALL fake_DestroyDescriptorPool(VkDevice device, VkDescriptorPool descriptorPool, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)descriptorPool; (void)pAllocator;
    released(ID(descriptorPool), DESCRIPTOR_POOL);
}
static VkResult VKAPI_CALL fake_AllocateDescriptorSets(VkDevice device, const VkDescriptorSetAllocateInfo* pAllocateInfo, VkDescriptorSet* pDescriptorSets) {
    (void)device; (void)pAllocateInfo; (void)pDescriptorSets;
    VkResult r = tick("AllocateDescriptorSets");
    for (unsigned i = 0; i < pAllocateInfo->descriptorSetCount; ++i)
        pDescriptorSets[i] = HANDLE(VkDescriptorSet, r == VK_SUCCESS ? acquired(DESCRIPTOR_SET, ID(pAllocateInfo->descriptorPool)) : 0xdead);
    return r;
}
static void VKAPI_CALL fake_UpdateDescriptorSets(VkDevice device, uint32_t descriptorWriteCount, const VkWriteDescriptorSet* pDescriptorWrites, uint32_t descriptorCopyCount, const VkCopyDescriptorSet* pDescriptorCopies) {
    (void)device; (void)descriptorWriteCount; (void)pDescriptorWrites; (void)descriptorCopyCount; (void)pDescriptorCopies;
    REQUIRE(descriptorWriteCount == 3); for (unsigned i = 0; i < descriptorWriteCount; ++i) { REQUIRE(pDescriptorWrites[i].dstBinding == i); REQUIRE(pDescriptorWrites[i].pBufferInfo->range != 0);
        const VkDescriptorBufferInfo *info = pDescriptorWrites[i].pBufferInfo;
        REQUIRE(info->offset % state.descriptor_align == 0);
        REQUIRE(info->offset <= state.objects[ID(info->buffer)].size);
        REQUIRE(info->range <= state.objects[ID(info->buffer)].size - info->offset);
        struct object *set = &state.objects[ID(pDescriptorWrites[i].dstSet)];
        REQUIRE(set->alive && !set->pending);
        set->bindings[i] = *info;
    }
}
static VkResult VKAPI_CALL fake_CreateCommandPool(VkDevice device, const VkCommandPoolCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkCommandPool* pCommandPool) {
    (void)device; (void)pCreateInfo; (void)pAllocator; (void)pCommandPool;
    VkResult r = tick("CreateCommandPool");
    unsigned id = r == VK_SUCCESS ? acquired(COMMAND_POOL, 0) : 0xdead;
    if (r == VK_SUCCESS) state.objects[id].usage = pCreateInfo->flags;
    *pCommandPool = HANDLE(VkCommandPool, id); return r;
}
static void VKAPI_CALL fake_DestroyCommandPool(VkDevice device, VkCommandPool commandPool, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)commandPool; (void)pAllocator;
    lock_state();
    if (state.teardown_gate) { state.teardown_entered = 1; changed(); struct timespec end = deadline();
        while (!state.allow_teardown) wait_changed(&end); }
    unlock_state(); released(ID(commandPool), COMMAND_POOL);
}
static VkResult VKAPI_CALL fake_AllocateCommandBuffers(VkDevice device, const VkCommandBufferAllocateInfo* pAllocateInfo, VkCommandBuffer* pCommandBuffers) {
    (void)device; (void)pAllocateInfo; (void)pCommandBuffers;
    VkResult r = tick("AllocateCommandBuffers"); *pCommandBuffers = HANDLE(VkCommandBuffer, r == VK_SUCCESS ? acquired(COMMAND_BUFFER, ID(pAllocateInfo->commandPool)) : 0xdead); return r;
}
static VkResult VKAPI_CALL fake_BeginCommandBuffer(VkCommandBuffer commandBuffer, const VkCommandBufferBeginInfo* pBeginInfo) {
    (void)pBeginInfo;
    VkResult status = tick("BeginCommandBuffer");
    struct object *command = &state.objects[ID(commandBuffer)];
    REQUIRE(command->alive && !command->pending);
    if (command->barriers) {
        REQUIRE(state.objects[command->owner].usage & VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT);
        command->barriers = 0;
        command->dispatch_count = 0;
        command->indirect_buffer = 0;
    }
    return status;
}
static void VKAPI_CALL fake_CmdPipelineBarrier(VkCommandBuffer commandBuffer, VkPipelineStageFlags srcStageMask, VkPipelineStageFlags dstStageMask, VkDependencyFlags dependencyFlags, uint32_t memoryBarrierCount, const VkMemoryBarrier* pMemoryBarriers, uint32_t bufferMemoryBarrierCount, const VkBufferMemoryBarrier* pBufferMemoryBarriers, uint32_t imageMemoryBarrierCount, const VkImageMemoryBarrier* pImageMemoryBarriers) {
    (void)pBufferMemoryBarriers; (void)pImageMemoryBarriers;
    REQUIRE(!dependencyFlags && memoryBarrierCount == 1 && !bufferMemoryBarrierCount && !imageMemoryBarrierCount);
    struct object *command = &state.objects[ID(commandBuffer)];
    unsigned barrier = command->barriers++;
    REQUIRE(barrier < (state.map_batch ? LINEA_GPU_PIPELINE_BATCH_LIMIT + 1u : (command->indirect_buffer ? 4u : 2u)));
    if (barrier == 0) {
        REQUIRE(srcStageMask == (VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT));
        REQUIRE(dstStageMask == VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
        REQUIRE(pMemoryBarriers[0].srcAccessMask == (VK_ACCESS_HOST_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT));
        REQUIRE(pMemoryBarriers[0].dstAccessMask == (VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT));
    } else if (command->indirect_buffer && barrier == command->classifier_barrier) {
        REQUIRE(srcStageMask == VK_PIPELINE_STAGE_TRANSFER_BIT);
        REQUIRE(dstStageMask == (VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT));
        REQUIRE(pMemoryBarriers[0].srcAccessMask == VK_ACCESS_TRANSFER_WRITE_BIT);
        REQUIRE(pMemoryBarriers[0].dstAccessMask == (VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT));
    } else if (command->indirect_buffer && barrier == command->classifier_barrier + 1) {
        REQUIRE(srcStageMask == VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT && dstStageMask == VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT);
        REQUIRE(pMemoryBarriers[0].srcAccessMask == VK_ACCESS_SHADER_WRITE_BIT);
        REQUIRE(pMemoryBarriers[0].dstAccessMask == VK_ACCESS_INDIRECT_COMMAND_READ_BIT);
    } else if (state.map_batch && dstStageMask == VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT) {
        REQUIRE(command->dispatch_count == barrier);
        REQUIRE(srcStageMask == VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
        REQUIRE(pMemoryBarriers[0].srcAccessMask == VK_ACCESS_SHADER_WRITE_BIT);
        REQUIRE(pMemoryBarriers[0].dstAccessMask == (VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT));
    } else {
        VkPipelineStageFlags expected_stages = VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
        VkAccessFlags expected_access = VK_ACCESS_SHADER_WRITE_BIT;
        if (command->indirect_buffer && (srcStageMask & VK_PIPELINE_STAGE_TRANSFER_BIT)) {
            expected_stages |= VK_PIPELINE_STAGE_TRANSFER_BIT;
            expected_access |= VK_ACCESS_TRANSFER_WRITE_BIT;
            ++state.classifier_host_barriers;
        }
        REQUIRE(srcStageMask == expected_stages && dstStageMask == VK_PIPELINE_STAGE_HOST_BIT);
        REQUIRE(pMemoryBarriers[0].srcAccessMask == expected_access && pMemoryBarriers[0].dstAccessMask == VK_ACCESS_HOST_READ_BIT);
    }
}
static void VKAPI_CALL fake_CmdBindPipeline(VkCommandBuffer commandBuffer, VkPipelineBindPoint pipelineBindPoint, VkPipeline pipeline) {
    (void)pipelineBindPoint;
    state.objects[ID(commandBuffer)].pipeline = ID(pipeline);
}
static void VKAPI_CALL fake_CmdBindDescriptorSets(VkCommandBuffer commandBuffer, VkPipelineBindPoint pipelineBindPoint, VkPipelineLayout layout, uint32_t firstSet, uint32_t descriptorSetCount, const VkDescriptorSet* pDescriptorSets, uint32_t dynamicOffsetCount, const uint32_t* pDynamicOffsets) {
    (void)pipelineBindPoint; (void)layout; (void)firstSet; (void)dynamicOffsetCount; (void)pDynamicOffsets;
    REQUIRE(descriptorSetCount == 1); state.objects[ID(commandBuffer)].bound = ID(*pDescriptorSets);
}
static void VKAPI_CALL fake_CmdPushConstants(VkCommandBuffer commandBuffer, VkPipelineLayout layout, VkShaderStageFlags stageFlags, uint32_t offset, uint32_t size, const void* pValues) {
    (void)commandBuffer; (void)layout; (void)stageFlags; (void)offset; (void)size; (void)pValues;
    REQUIRE(offset == 0 && (size == 4 || size == 8 || size == 16 || size == 32));
    lock_state();
    state.push_bytes = size;
    memcpy(state.push_words, pValues, size);
    unlock_state();
}
static void record_dispatch(struct object *command) {
    unsigned i = command->dispatch_count++;
    REQUIRE(i < (state.map_batch ? LINEA_GPU_PIPELINE_BATCH_LIMIT : 3u) && command->pipeline && command->bound);
    command->dispatch_pipelines[i] = command->pipeline;
    command->dispatch_sets[i] = command->bound;
    if (state.inspect_pipeline) command->dispatch_elements[i] = state.push_words[0];
}
static void VKAPI_CALL fake_CmdUpdateBuffer(VkCommandBuffer cmd, VkBuffer buffer, VkDeviceSize offset, VkDeviceSize size, const void *data) {
    struct object *command = &state.objects[ID(cmd)];
    struct object *target = &state.objects[ID(buffer)];
    REQUIRE(command->barriers == command->dispatch_count + 1 && !command->indirect_buffer);
    command->classifier_pass = command->dispatch_count;
    command->classifier_barrier = command->barriers;
    REQUIRE(target->usage == (VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT));
    REQUIRE(offset == 0 && size == 7 * sizeof(uint32_t) && target->size == size);
    uint32_t words[7]; memcpy(words, data, size);
    REQUIRE(words[0] > 0 && words[1] == 1 && words[2] == 1 && words[3] == 0 && words[4] == 1 && words[5] == 1);
    REQUIRE(words[6] == words[0] * 4 || words[6] == words[0] * 16 || words[6] == words[0] * 64);
    memcpy(state.objects[target->bound].bytes, data, size);
    command->indirect_buffer = ID(buffer);
}
static void VKAPI_CALL fake_CmdDispatch(VkCommandBuffer commandBuffer, uint32_t groupCountX, uint32_t groupCountY, uint32_t groupCountZ) {
    struct object *command = &state.objects[ID(commandBuffer)];
    const int classify = command->indirect_buffer && command->dispatch_count == command->classifier_pass;
    REQUIRE(command->barriers == command->dispatch_count + (classify ? 2u : 1u));
    if (state.inspect_pipeline) {
        REQUIRE(groupCountY > 0 && groupCountZ == 1 && command->dispatch_count < LINEA_GPU_PIPELINE_BATCH_LIMIT);
        command->dispatch_groups[command->dispatch_count] = groupCountX;
        command->dispatch_rows[command->dispatch_count] = groupCountY;
    }
    else REQUIRE(groupCountX == state.dispatched_x && groupCountY == state.dispatched_y && groupCountZ == 1);
    lock_state(); state.launched_width = state.objects[command->pipeline].local_width; unlock_state();
    if (classify) {
        struct object *set = &state.objects[command->bound];
        REQUIRE(ID(set->bindings[1].buffer) == command->indirect_buffer);
        if (state.classifier_reject) {
            struct object *scratch = &state.objects[command->indirect_buffer];
            uint32_t words[7]; memcpy(words, state.objects[scratch->bound].bytes, sizeof(words));
            words[0] = 0; words[3] = words[6];
            memcpy(state.objects[scratch->bound].bytes, words, sizeof(words));
        }
    }
    record_dispatch(command);
}
static void VKAPI_CALL fake_CmdDispatchIndirect(VkCommandBuffer cmd, VkBuffer buffer, VkDeviceSize offset) {
    struct object *command = &state.objects[ID(cmd)];
    REQUIRE(command->barriers == command->classifier_barrier + 2 && ID(buffer) == command->indirect_buffer);
    REQUIRE(command->dispatch_count == command->classifier_pass + 1 || command->dispatch_count == command->classifier_pass + 2);
    unsigned alternative = command->dispatch_count - command->classifier_pass - 1;
    REQUIRE(offset == alternative * 3 * sizeof(uint32_t));
    struct object *set = &state.objects[command->bound];
    REQUIRE(ID(set->bindings[1].buffer) != command->indirect_buffer);
    uint32_t groups[3]; memcpy(groups, state.objects[state.objects[ID(buffer)].bound].bytes + offset, sizeof(groups));
    uint32_t direct_groups;
    memcpy(&direct_groups, state.objects[state.objects[ID(buffer)].bound].bytes + 6 * sizeof(uint32_t),
        sizeof(direct_groups));
    const unsigned cells = state.objects[command->pipeline].matrix_cells_per_lane;
    if (!alternative) {
        REQUIRE(cells == 4 || cells == 16 || cells == 32);
        const unsigned groups_per_tile = cells * state.objects[command->pipeline].local_width / 64;
        REQUIRE(groups[0] == (state.classifier_reject ? 0u : direct_groups / groups_per_tile));
    } else {
        REQUIRE(!cells);
        REQUIRE(groups[0] == (state.classifier_reject ? direct_groups : 0u));
    }
    REQUIRE(groups[1] == 1 && groups[2] == 1);
    record_dispatch(command);
    ++state.indirect_calls;
}
static VkResult VKAPI_CALL fake_EndCommandBuffer(VkCommandBuffer commandBuffer) {
    struct object *command = &state.objects[ID(commandBuffer)];
    REQUIRE(command->barriers == (state.map_batch ? command->dispatch_count + 1 : (command->indirect_buffer ? 4u : 2u)));
    lock_state();
    if (command->indirect_buffer && state.hold_matrix_recording) {
        struct timespec end = deadline();
        state.matrix_recorded = 1;
        changed();
        while (!state.resume_matrix_recording) wait_changed(&end);
    }
    unlock_state();
    return tick("EndCommandBuffer");
}
static VkResult VKAPI_CALL fake_CreateFence(VkDevice device, const VkFenceCreateInfo* pCreateInfo, const VkAllocationCallbacks* pAllocator, VkFence* pFence) {
    (void)device; (void)pCreateInfo; (void)pAllocator; (void)pFence;
    VkResult r = tick("CreateFence"); *pFence = HANDLE(VkFence, r == VK_SUCCESS ? acquired(FENCE, 0) : 0xdead); return r;
}
static void VKAPI_CALL fake_DestroyFence(VkDevice device, VkFence fence, const VkAllocationCallbacks* pAllocator) {
    (void)device; (void)fence; (void)pAllocator;
    released(ID(fence), FENCE);
}
static VkResult VKAPI_CALL fake_ResetFences(VkDevice device, uint32_t count, const VkFence *fences) {
    (void)device;
    REQUIRE(count == 1);
    VkResult status = tick("ResetFences");
    lock_state();
    struct object *fence = &state.objects[ID(*fences)];
    REQUIRE(fence->alive && fence->kind == FENCE && !fence->pending && fence->signaled);
    if (status == VK_SUCCESS) {
        fence->signaled = 0;
        state.fence_entered[ID(*fences)] = 0;
        state.fence_allowed[ID(*fences)] = 0;
    }
    unlock_state();
    return status;
}
/* Count use per fence and per resource, including repeated bindings and two
 * simultaneous jobs. A global pending bit cannot validate shared-block use. */
static void pending_resources(unsigned fence, int delta) {
    struct object *command = &state.objects[state.objects[fence].bound];
    command->pending += delta; state.objects[command->owner].pending += delta;
    for (unsigned pass = 0; pass < command->dispatch_count; ++pass) {
        struct object *set = &state.objects[command->dispatch_sets[pass]];
        struct object *pipeline = &state.objects[command->dispatch_pipelines[pass]];
        REQUIRE(pipeline->alive);
        pipeline->pending += delta;
        set->pending += delta; state.objects[set->owner].pending += delta;
        for (unsigned i = 0; i < 3; ++i) {
            struct object *buffer = &state.objects[ID(set->bindings[i].buffer)];
            buffer->pending += delta; state.objects[buffer->bound].pending += delta;
        }
    }
}
static VkResult VKAPI_CALL fake_QueueSubmit(VkQueue queue, uint32_t submitCount, const VkSubmitInfo* pSubmits, VkFence fence) {
    (void)queue; (void)submitCount; (void)pSubmits; (void)fence;
    VkResult r = tick("QueueSubmit");
    if (r != VK_SUCCESS) return r;
    lock_state();
    struct object *completion = &state.objects[ID(fence)];
    REQUIRE(!completion->pending && !completion->signaled);
    completion->pending = 1;
    completion->bound = ID(*pSubmits->pCommandBuffers);
    pending_resources(ID(fence), 1);
    if (state.host_active) state.submit_host_overlap = 1;
    const struct object *command = &state.objects[completion->bound];
    if (state.inspect_pipeline) state.pipeline_dispatches = command->dispatch_count;
    if (state.plan_clock) {
        const unsigned width = state.objects[command->pipeline].local_width;
        if (state.materialized_local_ns[0] && command->dispatch_count == 2) {
            const unsigned first_width = state.objects[command->dispatch_pipelines[0]].local_width;
            state.plan_clock += state.materialized_local_ns[first_width == 32 ? 1 : (first_width == 128 ? 2 : 0)];
        } else if (state.local_ns[0]) state.plan_clock += state.local_ns[width == 32 ? 1 : (width == 128 ? 2 : 0)];
        else if (state.inspect_pipeline && !state.mixed_classification)
            state.plan_clock += command->dispatch_count > 1 ? state.classified_ns : state.regular_ns;
        else if (state.combined_ns && command->indirect_buffer && command->dispatch_count == 6)
            state.plan_clock += state.combined_ns;
        else state.plan_clock += command->indirect_buffer ? state.classified_ns : state.regular_ns;
    }
    ++state.queue_submits;
    ++state.gpu_pending;
    unlock_state();
    return r;
}
static VkResult VKAPI_CALL fake_WaitForFences(VkDevice device, uint32_t fenceCount, const VkFence* pFences, VkBool32 waitAll, uint64_t timeout) {
    (void)device; (void)fenceCount; (void)pFences; (void)waitAll; (void)timeout;
    REQUIRE(fenceCount == 1 && waitAll && timeout == UINT64_MAX);
    struct timespec end = deadline(); lock_state(); unsigned fence = ID(*pFences);
    REQUIRE(state.objects[fence].pending);
    state.wait_entered = 1; state.fence_entered[fence] = 1; changed();
    while (state.selective_completion ? !state.fence_allowed[fence] : !state.allow_completion) wait_changed(&end);
    VkResult result = state.fence_results[fence] != VK_SUCCESS ? state.fence_results[fence] : state.wait_result;
    /* Timeout/allocation failure does not prove that queued work completed. */
    if (result == VK_SUCCESS || result == VK_ERROR_DEVICE_LOST) {
        pending_resources(fence, -1); state.objects[fence].pending = 0; --state.gpu_pending;
        state.objects[fence].signaled = result == VK_SUCCESS;
    }
    changed(); unlock_state(); return result;
}
static VkResult VKAPI_CALL fake_CreateSemaphore(VkDevice device, const VkSemaphoreCreateInfo *info,
        const VkAllocationCallbacks *allocator, VkSemaphore *semaphore) {
    (void)device; (void)allocator;
    REQUIRE(info->sType == VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO && info->pNext && !state.semaphore_live);
    ++state.semaphore_calls;
    const VkResult status = tick("CreateSemaphore");
    if (status == VK_SUCCESS) {
        state.semaphore_live = 1;
        *semaphore = HANDLE(VkSemaphore, 1);
    }
    return status;
}
static void VKAPI_CALL fake_DestroySemaphore(VkDevice device, VkSemaphore semaphore, const VkAllocationCallbacks *allocator) {
    (void)device; (void)allocator;
    REQUIRE(state.semaphore_live && semaphore == HANDLE(VkSemaphore, 1));
    state.semaphore_live = 0;
}
static void VKAPI_CALL fake_ExportMetalObjects(VkDevice device, VkExportMetalObjectsInfoEXT *info) {
    (void)device;
    VkExportMetalDeviceInfoEXT *metal = (VkExportMetalDeviceInfoEXT *)info->pNext;
    VkExportMetalSharedEventInfoEXT *event = (VkExportMetalSharedEventInfoEXT *)metal->pNext;
    REQUIRE(state.semaphore_live && event->semaphore == HANDLE(VkSemaphore, 1));
    metal->mtlDevice = &metal_fixture_device;
    event->mtlSharedEvent = &metal_fixture_device;
}
static PFN_vkVoidFunction VKAPI_CALL fake_GetDeviceProcAddr(VkDevice device, const char *name) {
    (void)device;
    if (!strcmp(name, "vkCreateSemaphore")) return (PFN_vkVoidFunction)fake_CreateSemaphore;
    if (!strcmp(name, "vkDestroySemaphore")) return (PFN_vkVoidFunction)fake_DestroySemaphore;
    if (!strcmp(name, "vkExportMetalObjectsEXT")) return (PFN_vkVoidFunction)fake_ExportMetalObjects;
    return NULL;
}
static PFN_vkVoidFunction VKAPI_CALL fake_GetInstanceProcAddr(VkInstance instance, const char *name) {
    (void)instance;
    return !strcmp(name, "vkGetDeviceProcAddr") ? (PFN_vkVoidFunction)fake_GetDeviceProcAddr : NULL;
}
static void *test_dlsym(void *library, const char *name) {
    /* Optional extension lookup: the mock exposes only portable Vulkan. */
    if (!strcmp(name, "vkGetInstanceProcAddr")) {
        if (!state.metal_extension) return NULL;
        PFN_vkGetInstanceProcAddr function = fake_GetInstanceProcAddr;
        void *address = NULL;
        REQUIRE(sizeof(address) == sizeof(function));
        memcpy(&address, &function, sizeof(address));
        return address;
    }
    REQUIRE(library == &state); lock_state(); unsigned call = ++state.dlsym_calls; int missing = state.fail_symbol == call; unlock_state(); if (missing) return NULL;
    if (!strcmp(name, "vkEnumerateInstanceVersion")) { PFN_vkEnumerateInstanceVersion function = fake_EnumerateInstanceVersion; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkEnumerateInstanceExtensionProperties")) { PFN_vkEnumerateInstanceExtensionProperties function = fake_EnumerateInstanceExtensionProperties; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateInstance")) { PFN_vkCreateInstance function = fake_CreateInstance; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyInstance")) { PFN_vkDestroyInstance function = fake_DestroyInstance; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkEnumeratePhysicalDevices")) { PFN_vkEnumeratePhysicalDevices function = fake_EnumeratePhysicalDevices; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkGetPhysicalDeviceProperties")) { PFN_vkGetPhysicalDeviceProperties function = fake_GetPhysicalDeviceProperties; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkGetPhysicalDeviceProperties2")) { PFN_vkGetPhysicalDeviceProperties2 function = fake_GetPhysicalDeviceProperties2; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkGetPhysicalDeviceFeatures2")) { PFN_vkGetPhysicalDeviceFeatures2 function = fake_GetPhysicalDeviceFeatures2; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkGetPhysicalDeviceMemoryProperties")) { PFN_vkGetPhysicalDeviceMemoryProperties function = fake_GetPhysicalDeviceMemoryProperties; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkGetPhysicalDeviceQueueFamilyProperties")) { PFN_vkGetPhysicalDeviceQueueFamilyProperties function = fake_GetPhysicalDeviceQueueFamilyProperties; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkEnumerateDeviceExtensionProperties")) { PFN_vkEnumerateDeviceExtensionProperties function = fake_EnumerateDeviceExtensionProperties; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateDevice")) { PFN_vkCreateDevice function = fake_CreateDevice; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyDevice")) { PFN_vkDestroyDevice function = fake_DestroyDevice; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkGetDeviceQueue")) { PFN_vkGetDeviceQueue function = fake_GetDeviceQueue; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateBuffer")) { PFN_vkCreateBuffer function = fake_CreateBuffer; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyBuffer")) { PFN_vkDestroyBuffer function = fake_DestroyBuffer; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkGetBufferMemoryRequirements")) { PFN_vkGetBufferMemoryRequirements function = fake_GetBufferMemoryRequirements; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkAllocateMemory")) { PFN_vkAllocateMemory function = fake_AllocateMemory; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkFreeMemory")) { PFN_vkFreeMemory function = fake_FreeMemory; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkBindBufferMemory")) { PFN_vkBindBufferMemory function = fake_BindBufferMemory; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkMapMemory")) { PFN_vkMapMemory function = fake_MapMemory; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkUnmapMemory")) { PFN_vkUnmapMemory function = fake_UnmapMemory; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkFlushMappedMemoryRanges")) { PFN_vkFlushMappedMemoryRanges function = fake_FlushMappedMemoryRanges; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkInvalidateMappedMemoryRanges")) { PFN_vkInvalidateMappedMemoryRanges function = fake_InvalidateMappedMemoryRanges; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateShaderModule")) { PFN_vkCreateShaderModule function = fake_CreateShaderModule; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyShaderModule")) { PFN_vkDestroyShaderModule function = fake_DestroyShaderModule; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateDescriptorSetLayout")) { PFN_vkCreateDescriptorSetLayout function = fake_CreateDescriptorSetLayout; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyDescriptorSetLayout")) { PFN_vkDestroyDescriptorSetLayout function = fake_DestroyDescriptorSetLayout; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreatePipelineLayout")) { PFN_vkCreatePipelineLayout function = fake_CreatePipelineLayout; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyPipelineLayout")) { PFN_vkDestroyPipelineLayout function = fake_DestroyPipelineLayout; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateComputePipelines")) { PFN_vkCreateComputePipelines function = fake_CreateComputePipelines; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyPipeline")) { PFN_vkDestroyPipeline function = fake_DestroyPipeline; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateDescriptorPool")) { PFN_vkCreateDescriptorPool function = fake_CreateDescriptorPool; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyDescriptorPool")) { PFN_vkDestroyDescriptorPool function = fake_DestroyDescriptorPool; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkAllocateDescriptorSets")) { PFN_vkAllocateDescriptorSets function = fake_AllocateDescriptorSets; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkUpdateDescriptorSets")) { PFN_vkUpdateDescriptorSets function = fake_UpdateDescriptorSets; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateCommandPool")) { PFN_vkCreateCommandPool function = fake_CreateCommandPool; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyCommandPool")) { PFN_vkDestroyCommandPool function = fake_DestroyCommandPool; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkAllocateCommandBuffers")) { PFN_vkAllocateCommandBuffers function = fake_AllocateCommandBuffers; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkBeginCommandBuffer")) { PFN_vkBeginCommandBuffer function = fake_BeginCommandBuffer; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCmdPipelineBarrier")) { PFN_vkCmdPipelineBarrier function = fake_CmdPipelineBarrier; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCmdBindPipeline")) { PFN_vkCmdBindPipeline function = fake_CmdBindPipeline; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCmdBindDescriptorSets")) { PFN_vkCmdBindDescriptorSets function = fake_CmdBindDescriptorSets; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCmdPushConstants")) { PFN_vkCmdPushConstants function = fake_CmdPushConstants; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCmdUpdateBuffer")) { PFN_vkCmdUpdateBuffer function = fake_CmdUpdateBuffer; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCmdDispatchIndirect")) { PFN_vkCmdDispatchIndirect function = fake_CmdDispatchIndirect; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCmdDispatch")) { PFN_vkCmdDispatch function = fake_CmdDispatch; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkEndCommandBuffer")) { PFN_vkEndCommandBuffer function = fake_EndCommandBuffer; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkCreateFence")) { PFN_vkCreateFence function = fake_CreateFence; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkDestroyFence")) { PFN_vkDestroyFence function = fake_DestroyFence; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkQueueSubmit")) { PFN_vkQueueSubmit function = fake_QueueSubmit; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkResetFences")) { PFN_vkResetFences function = fake_ResetFences; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    if (!strcmp(name, "vkWaitForFences")) { PFN_vkWaitForFences function = fake_WaitForFences; void *address = NULL; REQUIRE(sizeof(address) == sizeof(function)); memcpy(&address, &function, sizeof(address)); return address; }
    REQUIRE(0); return NULL;
}
