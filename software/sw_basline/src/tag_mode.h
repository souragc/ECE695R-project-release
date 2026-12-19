#ifndef TAG_MODE_H
#define TAG_MODE_H

/* Name of the design point this binary is built for (UserConfig.cmake defines),
 * printed as a label so every UART log says which mode it came from. */
#if !defined(TAG_HW)
#define TAG_MODE "SW"
#elif defined(TAG_HW_RETAG) && defined(TAG_HW_LFSR)
#define TAG_MODE "HW+retag+LFSR"
#elif defined(TAG_HW_RETAG)
#define TAG_MODE "HW+retag"
#elif defined(TAG_HW_LFSR)
#define TAG_MODE "HW+LFSR"
#else
#define TAG_MODE "HW"
#endif

#endif
