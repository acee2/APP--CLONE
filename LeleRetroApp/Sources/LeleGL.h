#ifndef LELE_GL_H
#define LELE_GL_H
#ifdef __cplusplus
extern "C" {
#endif
// Registers the OpenGL ES hooks with the libretro host (call once, from any thread).
void lele_gl_install(void);
#ifdef __cplusplus
}
#endif
#endif
