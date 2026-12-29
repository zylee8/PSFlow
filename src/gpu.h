#pragma once
#include "queue.h"
#include <windows.h>
#include <memory>
namespace ps {
struct Monitor {
    std::atomic<unsigned> target{60}, screen{60}, submitted{0}, generated{0}, rejected{0};
    std::atomic<int> width{0},height{0},volume{65};
};
// Construct, run and destroy exclusively on the presentation worker.
class Display {
    struct Impl;
    std::unique_ptr<Impl> p;
public:
    explicit Display(HWND window);
    ~Display();
    void present(Queue &queue, Monitor &monitor, const std::atomic<bool> &stop);
    static int probe();   // No window, PS5, camera or audio access.
};
}
