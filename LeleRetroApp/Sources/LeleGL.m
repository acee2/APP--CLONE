// LeleRetro - OpenGL ES layer used by 3D cores (PSP, PS2, N64...). Original code.
#import <Foundation/Foundation.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>
#import <OpenGLES/ES3/glext.h>
#include <dlfcn.h>
#include "LeleHost.h"
#include "LeleGL.h"

static EAGLContext *g_ctx;
static GLuint g_fbo, g_color, g_depth;
static unsigned g_w, g_h;

static int gl_create(int major)
{
    EAGLContext *c = nil;
    if (major >= 3) c = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
    if (!c) c = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    if (!c) return 0;
    if (![EAGLContext setCurrentContext:c]) return 0;
    g_ctx = c;
    return 1;
}

static void gl_free_fbo(void)
{
    if (g_fbo) { glDeleteFramebuffers(1, &g_fbo); g_fbo = 0; }
    if (g_color) { glDeleteRenderbuffers(1, &g_color); g_color = 0; }
    if (g_depth) { glDeleteRenderbuffers(1, &g_depth); g_depth = 0; }
}

static int gl_setup(unsigned w, unsigned h, int depth, int stencil)
{
    if (!g_ctx) return 0;
    [EAGLContext setCurrentContext:g_ctx];
    gl_free_fbo();
    g_w = w; g_h = h;
    glGenFramebuffers(1, &g_fbo);
    glGenRenderbuffers(1, &g_color);
    glGenRenderbuffers(1, &g_depth);
    glBindRenderbuffer(GL_RENDERBUFFER, g_color);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, (GLsizei)w, (GLsizei)h);
    glBindRenderbuffer(GL_RENDERBUFFER, g_depth);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, (GLsizei)w, (GLsizei)h);
    glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, g_color);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, g_depth);
    GLenum st = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    (void)depth; (void)stencil;
    return st == GL_FRAMEBUFFER_COMPLETE;
}

static uint32_t gl_fbo(void) { return g_fbo; }

static void *gl_proc(const char *name) { return dlsym(RTLD_DEFAULT, name); }

static void gl_readback(uint8_t *rgba, unsigned w, unsigned h)
{
    if (!g_ctx || !g_fbo) return;
    glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    glReadPixels(0, 0, (GLsizei)w, (GLsizei)h, GL_RGBA, GL_UNSIGNED_BYTE, rgba);
}

static void gl_destroy(void)
{
    if (g_ctx) {
        [EAGLContext setCurrentContext:g_ctx];
        gl_free_fbo();
        [EAGLContext setCurrentContext:nil];
        g_ctx = nil;
    }
}

void lele_gl_install(void)
{
    static LeleGLHooks hooks;
    hooks.create = gl_create;
    hooks.setup = gl_setup;
    hooks.fbo = gl_fbo;
    hooks.proc = gl_proc;
    hooks.readback = gl_readback;
    hooks.destroy = gl_destroy;
    lele_set_gl_hooks(&hooks);
}
