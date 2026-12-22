#pragma once

#include "doof_runtime.hpp"

#include <cstdint>
#include <cstdlib>
#include <memory>
#include <string>
#include <vector>

namespace doof_game {

class NativeTexture;

class NativeGameSurface {
public:
    NativeGameSurface(void* device, void* commandQueue, void* layer);
    ~NativeGameSurface();

    int32_t pixelWidth() const;
    int32_t pixelHeight() const;
    double scale() const;
    int64_t metalDeviceHandle() const;
    int64_t metalCommandQueueHandle() const;
    int64_t metalLayerHandle() const;

    // A surface with no window: frames render into an offscreen render
    // target texture instead of a drawable. Used by headless apps.
    static doof::Result<std::shared_ptr<NativeGameSurface>, std::string> createOffscreen(
        int32_t pixelWidth,
        int32_t pixelHeight,
        double scale
    );
    bool isOffscreen() const;
    // The render target an offscreen surface draws into, or null.
    std::shared_ptr<NativeTexture> offscreenTexture() const;

private:
    struct Impl;
    std::shared_ptr<Impl> impl_;
};

class NativeTexture {
public:
    static doof::Result<std::shared_ptr<NativeTexture>, std::string> load(
        const std::string& path,
        int64_t metalDeviceHandle
    );
    static doof::Result<std::shared_ptr<NativeTexture>, std::string> createRgba(
        const std::shared_ptr<std::vector<uint8_t>>& data,
        int32_t pixelWidth,
        int32_t pixelHeight,
        int32_t alphaMode,
        int64_t metalDeviceHandle
    );
    static doof::Result<std::shared_ptr<NativeTexture>, std::string> createAlpha4(
        const std::shared_ptr<std::vector<uint8_t>>& data,
        int32_t pixelWidth,
        int32_t pixelHeight,
        int64_t metalDeviceHandle
    );
    // A texture that render passes can draw into and that can be sampled
    // and read back. Uses the same color format as window drawables.
    static doof::Result<std::shared_ptr<NativeTexture>, std::string> createRenderTarget(
        int32_t pixelWidth,
        int32_t pixelHeight,
        int64_t metalDeviceHandle
    );
    NativeTexture(void* texture, int32_t pixelWidth, int32_t pixelHeight);
    ~NativeTexture();

    int32_t pixelWidth() const;
    int32_t pixelHeight() const;
    int64_t metalTextureHandle() const;
    bool isRenderTarget() const;
    // Copies the texture to CPU memory as premultiplied RGBA rows, top row
    // first. Waits for queued GPU work on `commandQueueHandle` to finish.
    doof::Result<std::shared_ptr<std::vector<uint8_t>>, std::string> readRgba(int64_t commandQueueHandle) const;

private:
    friend class NativeRenderFrame;

    struct Impl;
    std::shared_ptr<Impl> impl_;
};

class NativeDepthTexture {
public:
    static doof::Result<std::shared_ptr<NativeDepthTexture>, std::string> create(
        int32_t pixelWidth,
        int32_t pixelHeight,
        int64_t metalDeviceHandle
    );
    NativeDepthTexture(void* texture, int32_t pixelWidth, int32_t pixelHeight);
    ~NativeDepthTexture();

    int32_t pixelWidth() const;
    int32_t pixelHeight() const;
    int64_t metalTextureHandle() const;

private:
    struct Impl;
    std::shared_ptr<Impl> impl_;
};

class NativeRenderPass {
public:
    ~NativeRenderPass();

    void end();
    int64_t metalRenderCommandEncoderHandle() const;
    int64_t metalCommandBufferHandle() const;
    int64_t metalDeviceHandle() const;
    bool hasColorAttachment() const;
    bool hasDepthAttachment() const;

private:
    friend class NativeRenderFrame;

    NativeRenderPass(void* encoder, void* commandBuffer, void* device, int32_t blendMode, bool hasColor, bool hasDepth);

    struct Impl;
    std::shared_ptr<Impl> impl_;
};

class NativeRenderFrame {
public:
    static std::shared_ptr<NativeRenderFrame> create(std::shared_ptr<NativeGameSurface> surface);
    // A frame that never touches the window: only texture and depth passes
    // draw anything, and committing waits for the GPU instead of presenting.
    static std::shared_ptr<NativeRenderFrame> createOffscreen(std::shared_ptr<NativeGameSurface> surface);
    ~NativeRenderFrame();

    std::shared_ptr<NativeRenderPass> beginPass(
        int32_t clearKind,
        double clearRed,
        double clearGreen,
        double clearBlue,
        double clearAlpha,
        double clearDepth,
        int32_t depthMode,
        int32_t blendMode,
        int32_t windingMode,
        int32_t cullMode
    );
    std::shared_ptr<NativeRenderPass> beginDepthPass(
        std::shared_ptr<NativeDepthTexture> depthTexture,
        double clearDepth,
        int32_t depthMode,
        int32_t blendMode,
        int32_t windingMode,
        int32_t cullMode
    );
    std::shared_ptr<NativeRenderPass> beginTexturePass(
        std::shared_ptr<NativeTexture> target,
        int32_t clearKind,
        double clearRed,
        double clearGreen,
        double clearBlue,
        double clearAlpha,
        double clearDepth,
        int32_t depthMode,
        int32_t blendMode,
        int32_t windingMode,
        int32_t cullMode
    );
    void commit();

private:
    NativeRenderFrame(std::shared_ptr<NativeGameSurface> surface, bool offscreen);

    struct Impl;
    std::shared_ptr<Impl> impl_;
};

class NativeGameEvent {
public:
    NativeGameEvent(
        int32_t kindCode,
        int32_t keyCode = 0,
        int32_t mouseButtonCode = 0,
        double x = 0.0,
        double y = 0.0,
        double deltaX = 0.0,
        double deltaY = 0.0,
        double panDeltaX = 0.0,
        double panDeltaY = 0.0,
        double scrollDeltaX = 0.0,
        double scrollDeltaY = 0.0,
        int32_t pixelWidth = 0,
        int32_t pixelHeight = 0,
        double magnificationDelta = 0.0,
        int32_t controllerSlotCode = 0,
        const std::string& controllerName = ""
    );

    static std::shared_ptr<NativeGameEvent> create(
        int32_t kindCode,
        int32_t keyCode,
        int32_t mouseButtonCode,
        double x,
        double y,
        double deltaX,
        double deltaY,
        double panDeltaX,
        double panDeltaY,
        double scrollDeltaX,
        double scrollDeltaY,
        int32_t pixelWidth,
        int32_t pixelHeight,
        double magnificationDelta,
        int32_t controllerSlotCode,
        const std::string& controllerName
    ) {
        return std::make_shared<NativeGameEvent>(
            kindCode, keyCode, mouseButtonCode, x, y, deltaX, deltaY, panDeltaX, panDeltaY,
            scrollDeltaX, scrollDeltaY, pixelWidth, pixelHeight, magnificationDelta,
            controllerSlotCode, controllerName
        );
    }

    int32_t kindCode() const;
    int32_t keyCode() const;
    int32_t mouseButtonCode() const;
    int32_t controllerSlotCode() const;
    std::string controllerName() const;
    double x() const;
    double y() const;
    double deltaX() const;
    double deltaY() const;
    double panDeltaX() const;
    double panDeltaY() const;
    double scrollDeltaX() const;
    double scrollDeltaY() const;
    int32_t pixelWidth() const;
    int32_t pixelHeight() const;
    double magnificationDelta() const;

private:
    int32_t kindCode_;
    int32_t keyCode_;
    int32_t mouseButtonCode_;
    int32_t controllerSlotCode_;
    std::string controllerName_;
    double x_;
    double y_;
    double deltaX_;
    double deltaY_;
    double panDeltaX_;
    double panDeltaY_;
    double scrollDeltaX_;
    double scrollDeltaY_;
    int32_t pixelWidth_;
    int32_t pixelHeight_;
    double magnificationDelta_;
};

class NativeInputState {
public:
    NativeInputState();
    ~NativeInputState();

    static std::shared_ptr<NativeInputState> create() { return std::make_shared<NativeInputState>(); }

    bool isKeyDownCode(int32_t key) const;
    bool isMouseButtonDownCode(int32_t button) const;
    bool isControllerConnectedCode(int32_t slot) const;
    std::string controllerNameCode(int32_t slot) const;
    bool isControllerButtonDownCode(int32_t slot, int32_t button) const;
    double controllerAxisCode(int32_t slot, int32_t axis) const;
    double mouseX() const;
    double mouseY() const;
    double mouseDeltaX() const;
    double mouseDeltaY() const;
    double panDeltaX() const;
    double panDeltaY() const;
    double scrollDeltaX() const;
    double scrollDeltaY() const;
    double magnificationDelta() const;
    void resetFrameDeltas();
    void setKeyDownCode(int32_t key, bool isDown);
    void setMouseButtonDownCode(int32_t button, bool isDown);
    void setControllerConnectedCode(int32_t slot, const std::string& name, bool isConnected);
    void setControllerButtonDownCode(int32_t slot, int32_t button, bool isDown);
    void setControllerAxisCode(int32_t slot, int32_t axis, double value);
    void setMousePosition(double x, double y);
    void addMouseDelta(double x, double y);
    void addPanDelta(double x, double y);
    void addScrollDelta(double x, double y);
    void addMagnificationDelta(double delta);

private:
    friend doof::Result<void, std::string> runNativeGameApp(
        const std::string& title,
        bool continuousRendering,
        doof::callback<void(std::shared_ptr<NativeGameEvent>, std::shared_ptr<NativeInputState>)> onEvent,
        doof::callback<void(std::shared_ptr<NativeGameSurface>, std::shared_ptr<NativeInputState>)> onRender,
        doof::callback<int32_t()> drainEvents
    );

    struct Impl;
    std::shared_ptr<Impl> impl_;
};

class NativeGameApp {
public:
    static std::shared_ptr<NativeGameApp> create(
        const std::string& title,
        bool windowed,
        int32_t windowWidth,
        int32_t windowHeight
    );
    ~NativeGameApp();

    std::shared_ptr<NativeGameSurface> surface() const;
    std::shared_ptr<NativeInputState> input() const;
    double fps() const;
    doof::Result<void, std::string> run(
        bool continuousRendering,
        doof::callback<void(std::shared_ptr<NativeGameEvent>, std::shared_ptr<NativeInputState>)> onEvent,
        doof::callback<void(std::shared_ptr<NativeGameSurface>, std::shared_ptr<NativeInputState>)> onRender,
        doof::callback<int32_t()> drainEvents
    );

private:
    NativeGameApp(const std::string& title, bool windowed, int32_t windowWidth, int32_t windowHeight);

    struct Impl;
    std::shared_ptr<Impl> impl_;
};

doof::Result<void, std::string> runNativeGameApp(
    const std::string& title,
    bool windowed,
    int32_t windowWidth,
    int32_t windowHeight,
    bool continuousRendering,
    doof::callback<void(std::shared_ptr<NativeGameEvent>, std::shared_ptr<NativeInputState>)> onEvent,
    doof::callback<void(std::shared_ptr<NativeGameSurface>, std::shared_ptr<NativeInputState>)> onRender,
    doof::callback<int32_t()> drainEvents
);

// Reads an environment variable, or "" when it is unset. Headless runs are
// configured through DOOF_GAME_* variables.
inline std::string gameEnvironmentValue(const std::string& name) {
    const char* value = std::getenv(name.c_str());
    return value != nullptr ? std::string(value) : std::string();
}

void requestGameAppWake();
void requestGameAppRender();
void requestGameAppStop();
void beginGameAppPanGesture(double x, double y);
void updateGameAppPanGesture(double x, double y);
void endGameAppPanGesture();
void cancelGameAppPanGesture();
void cancelGameAppPanInertia();

}  // namespace doof_game
