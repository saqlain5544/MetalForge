#ifndef METALFORGE_H
#define METALFORGE_H

#include "mf_version.h"
#include "mf_anim.h"
#include "mf_math.h"
#include "mf_utf8.h"
#include "mf_memory.h"
#include "mf_concurrent.h"
#include "mf_a11y.h"
#include "mf_layout.h"
#include "mf_simd.h"
#include "mf_oklch.h"
#include "mf_geom.h"
#include "mf_telemetry.h"
#include "mf_platform.h"
#include "mf_audio.h"
#include "mf_flexbox.h"
#include "mf_reactive.h"
#include "mf_text_buffer.h"
#include "mf_svg.h"
#include "mf_charts.h"
#include "mf_style.h"
#include "mf_canvas.h"
#include "mf_css.h"
#include "mf_dom.h"
#include "mf_dom_tools.h"
#include "mf_dom_app.h"

#ifdef __OBJC__
#include "mf_metal.h"
#include "mf_ui.h"
#include "mf_css_metal.h"
#include "mf_dom_metal.h"
#endif

#define METALFORGE_VERSION_MAJOR MF_VERSION_MAJOR
#define METALFORGE_VERSION_MINOR MF_VERSION_MINOR
#define METALFORGE_VERSION_PATCH MF_VERSION_PATCH

#endif /* METALFORGE_H */
