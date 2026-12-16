#import "SMBRenderView.h"
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES2/gl.h>
#import <OpenGLES/ES2/glext.h>
#import <QuartzCore/QuartzCore.h>

static const char *kVertexShaderSrc =
    "attribute vec2 aPos;\n"
    "attribute vec2 aTex;\n"
    "varying vec2 vTex;\n"
    "void main() {\n"
    "  vTex = aTex;\n"
    "  gl_Position = vec4(aPos, 0.0, 1.0);\n"
    "}\n";

static const char *kFragmentShaderSrc =
    "precision mediump float;\n"
    "varying vec2 vTex;\n"
    "uniform sampler2D uTexture;\n"
    "void main() {\n"
    "  gl_FragColor = texture2D(uTexture, vTex);\n"
    "}\n";

@implementation SMBRenderView {
  EAGLContext *_context;
  GLuint _framebuffer;
  GLuint _renderbuffer;
  GLint _backingWidth;
  GLint _backingHeight;
  GLuint _program;
  GLuint _texture;
  GLint _posAttr;
  GLint _texAttr;
  GLint _texUniform;
  BOOL _glReady;
}

+ (Class)layerClass {
  return [CAEAGLLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  if (self) {
    self.contentScaleFactor = [[UIScreen mainScreen] scale];
    CAEAGLLayer *eaglLayer = (CAEAGLLayer *)self.layer;
    eaglLayer.opaque = YES;
    eaglLayer.drawableProperties = @{
      kEAGLDrawablePropertyRetainedBacking : @NO,
      kEAGLDrawablePropertyColorFormat : kEAGLColorFormatRGBA8
    };

    _context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    if (_context && [EAGLContext setCurrentContext:_context]) {
      [self setupGL];
    }
  }
  return self;
}

- (void)dealloc {
  if ([EAGLContext currentContext] == _context) {
    [EAGLContext setCurrentContext:nil];
  }
  if (_context) {
    [EAGLContext setCurrentContext:_context];
    if (_texture) glDeleteTextures(1, &_texture);
    if (_program) glDeleteProgram(_program);
    if (_renderbuffer) glDeleteRenderbuffers(1, &_renderbuffer);
    if (_framebuffer) glDeleteFramebuffers(1, &_framebuffer);
    [EAGLContext setCurrentContext:nil];
  }
}

- (GLuint)compileShader:(GLenum)type source:(const char *)src {
  GLuint shader = glCreateShader(type);
  glShaderSource(shader, 1, &src, NULL);
  glCompileShader(shader);
  GLint status = 0;
  glGetShaderiv(shader, GL_COMPILE_STATUS, &status);
  if (!status) {
    glDeleteShader(shader);
    return 0;
  }
  return shader;
}

- (void)setupGL {
  glGenFramebuffers(1, &_framebuffer);
  glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);

  glGenRenderbuffers(1, &_renderbuffer);
  glBindRenderbuffer(GL_RENDERBUFFER, _renderbuffer);
  [_context renderbufferStorage:GL_RENDERBUFFER fromDrawable:(CAEAGLLayer *)self.layer];
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _renderbuffer);

  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &_backingWidth);
  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &_backingHeight);

  GLuint vs = [self compileShader:GL_VERTEX_SHADER source:kVertexShaderSrc];
  GLuint fs = [self compileShader:GL_FRAGMENT_SHADER source:kFragmentShaderSrc];
  _program = glCreateProgram();
  glAttachShader(_program, vs);
  glAttachShader(_program, fs);
  glLinkProgram(_program);
  glDeleteShader(vs);
  glDeleteShader(fs);

  _posAttr = glGetAttribLocation(_program, "aPos");
  _texAttr = glGetAttribLocation(_program, "aTex");
  _texUniform = glGetUniformLocation(_program, "uTexture");

  glGenTextures(1, &_texture);
  glBindTexture(GL_TEXTURE_2D, _texture);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 256, 240, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);

  _glReady = YES;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  if (!_context || ![EAGLContext setCurrentContext:_context]) return;

  glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
  glBindRenderbuffer(GL_RENDERBUFFER, _renderbuffer);
  [_context renderbufferStorage:GL_RENDERBUFFER fromDrawable:(CAEAGLLayer *)self.layer];
  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &_backingWidth);
  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &_backingHeight);
}

- (void)drawQuad {
  static const GLfloat kQuadVertices[] = {
    -1.0f, -1.0f,  0.0f, 1.0f,
     1.0f, -1.0f,  1.0f, 1.0f,
    -1.0f,  1.0f,  0.0f, 0.0f,
     1.0f,  1.0f,  1.0f, 0.0f,
  };

  glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
  glViewport(0, 0, _backingWidth, _backingHeight);
  glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
  glClear(GL_COLOR_BUFFER_BIT);

  // Preserve 256:240 (16:15) NES aspect inside the view
  GLint vpX = 0, vpY = 0, vpW = _backingWidth, vpH = _backingHeight;
  if (_backingWidth > 0 && _backingHeight > 0) {
    float targetAspect = 256.0f / 240.0f;
    float viewAspect = (float)_backingWidth / (float)_backingHeight;
    if (viewAspect > targetAspect) {
      vpW = (GLint)(_backingHeight * targetAspect);
      vpX = (_backingWidth - vpW) / 2;
    } else {
      vpH = (GLint)(_backingWidth / targetAspect);
      vpY = (_backingHeight - vpH) / 2;
    }
  }
  glViewport(vpX, vpY, vpW, vpH);

  glUseProgram(_program);
  glActiveTexture(GL_TEXTURE0);
  glBindTexture(GL_TEXTURE_2D, _texture);
  glUniform1i(_texUniform, 0);

  glEnableVertexAttribArray((GLuint)_posAttr);
  glEnableVertexAttribArray((GLuint)_texAttr);
  glVertexAttribPointer((GLuint)_posAttr, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), kQuadVertices);
  glVertexAttribPointer((GLuint)_texAttr, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), kQuadVertices + 2);
  glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);

  glBindRenderbuffer(GL_RENDERBUFFER, _renderbuffer);
  [_context presentRenderbuffer:GL_RENDERBUFFER];
}

- (void)uploadRGBAFrame:(const uint8_t *)rgbaBytes {
  if (!_glReady || !rgbaBytes) return;
  if (![EAGLContext setCurrentContext:_context]) return;

  glBindTexture(GL_TEXTURE_2D, _texture);
  glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 256, 240, GL_RGBA, GL_UNSIGNED_BYTE, rgbaBytes);
  [self drawQuad];
}

- (void)clearToBlack {
  if (!_glReady) return;
  if (![EAGLContext setCurrentContext:_context]) return;

  glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
  glViewport(0, 0, _backingWidth, _backingHeight);
  glClearColor(0.05f, 0.05f, 0.07f, 1.0f);
  glClear(GL_COLOR_BUFFER_BIT);
  glBindRenderbuffer(GL_RENDERBUFFER, _renderbuffer);
  [_context presentRenderbuffer:GL_RENDERBUFFER];
}

@end
