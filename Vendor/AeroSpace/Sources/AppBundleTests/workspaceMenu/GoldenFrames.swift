// The frames the layout pass asks for, recorded by GoldenFramesTest. Don't edit this by hand. To record it again:
//
//     WM_RECORD_GOLDEN=1 swift test --scratch-path build/swiftpm-test --filter GoldenFramesTest
//
// and read the diff: every changed line is a window that goes somewhere else than before.
//
// One line for each case. Each window has its label, its top left corner and its size, in points. A window without a
// size was only moved, and "stays" means that nothing was asked of it.
let goldenFrames = """
free tiling, wide, 1: w1 0,25 1920x1054
free tiling, wide, 2: w1 0,25 960x1054; w2 960,25 960x1054
free tiling, wide, 3: w1 0,25 640x1054; w2 640,25 640x1054; w3 1280,25 640x1054
free tiling, wide, 4: w1 0,25 480x1054; w2 480,25 480x1054; w3 960,25 480x1054; w4 1440,25 480x1054
free tiling, wide, 5: w1 0,25 384x1054; w2 384,25 384x1054; w3 768,25 384x1054; w4 1152,25 384x1054; w5 1536,25 384x1054
free tiling, wide, gaps, 1: w1 8,37 1892x1036
free tiling, wide, gaps, 2: w1 8,37 939x1036; w2 961,37 939x1036
free tiling, wide, gaps, 3: w1 8,37 623.67x1036; w2 645.67,37 616.67x1036; w3 1276.33,37 623.67x1036
free tiling, wide, gaps, 4: w1 8,37 466x1036; w2 488,37 459x1036; w3 961,37 459x1036; w4 1434,37 466x1036
free tiling, wide, gaps, 5: w1 8,37 371.4x1036; w2 393.4,37 364.4x1036; w3 771.8,37 364.4x1036; w4 1150.2,37 364.4x1036; w5 1528.6,37 371.4x1036
free tiling, tall, 1: w1 0,25 1080x1894
free tiling, tall, 2: w1 0,25 1080x947; w2 0,972 1080x947
free tiling, tall, 3: w1 0,25 1080x631.33; w2 0,656.33 1080x631.33; w3 0,1287.67 1080x631.33
free tiling, tall, 4: w1 0,25 1080x473.5; w2 0,498.5 1080x473.5; w3 0,972 1080x473.5; w4 0,1445.5 1080x473.5
free tiling, tall, 5: w1 0,25 1080x378.8; w2 0,403.8 1080x378.8; w3 0,782.6 1080x378.8; w4 0,1161.4 1080x378.8; w5 0,1540.2 1080x378.8
free tiling, tall, gaps, 1: w1 8,37 1052x1876
free tiling, tall, gaps, 2: w1 8,37 1052x933; w2 8,980 1052x933
free tiling, tall, gaps, 3: w1 8,37 1052x620.33; w2 8,667.33 1052x615.33; w3 8,1292.67 1052x620.33
free tiling, tall, gaps, 4: w1 8,37 1052x464; w2 8,511 1052x459; w3 8,980 1052x459; w4 8,1449 1052x464
free tiling, tall, gaps, 5: w1 8,37 1052x370.2; w2 8,417.2 1052x365.2; w3 8,792.4 1052x365.2; w4 8,1167.6 1052x365.2; w5 8,1542.8 1052x370.2
main window, wide, 1: w1 0,25 1920x1054
main window, wide, 2: w1 0,25 1152x1054; w2 1152,25 768x1054
main window, wide, 3: w1 0,25 1152x1054; w2 1152,25 768x527; w3 1152,552 768x527
main window, wide, 4: w1 0,25 1152x1054; w2 1152,25 768x351.33; w3 1152,376.33 768x351.33; w4 1152,727.67 768x351.33
main window, wide, 5: w1 0,25 1152x1054; w2 1152,25 768x263.5; w3 1152,288.5 768x263.5; w4 1152,552 768x263.5; w5 1152,815.5 768x263.5
main window, wide, gaps, 1: w1 8,37 1892x1036
main window, wide, gaps, 2: w1 8,37 1128.2x1036; w2 1150.2,37 749.8x1036
main window, wide, gaps, 3: w1 8,37 1128.2x1036; w2 1150.2,37 749.8x513; w3 1150.2,560 749.8x513
main window, wide, gaps, 4: w1 8,37 1128.2x1036; w2 1150.2,37 749.8x340.33; w3 1150.2,387.33 749.8x335.33; w4 1150.2,732.67 749.8x340.33
main window, wide, gaps, 5: w1 8,37 1128.2x1036; w2 1150.2,37 749.8x254; w3 1150.2,301 749.8x249; w4 1150.2,560 749.8x249; w5 1150.2,819 749.8x254
main window, tall, 1: w1 0,25 1080x1894
main window, tall, 2: w1 0,25 1080x1136.4; w2 0,1161.4 1080x757.6
main window, tall, 3: w1 0,25 1080x1136.4; w2 0,1161.4 540x757.6; w3 540,1161.4 540x757.6
main window, tall, 4: w1 0,25 1080x1136.4; w2 0,1161.4 360x757.6; w3 360,1161.4 360x757.6; w4 720,1161.4 360x757.6
main window, tall, 5: w1 0,25 1080x1136.4; w2 0,1161.4 270x757.6; w3 270,1161.4 270x757.6; w4 540,1161.4 270x757.6; w5 810,1161.4 270x757.6
main window, tall, gaps, 1: w1 8,37 1052x1876
main window, tall, gaps, 2: w1 8,37 1052x1120.6; w2 8,1167.6 1052x745.4
main window, tall, gaps, 3: w1 8,37 1052x1120.6; w2 8,1167.6 519x745.4; w3 541,1167.6 519x745.4
main window, tall, gaps, 4: w1 8,37 1052x1120.6; w2 8,1167.6 343.67x745.4; w3 365.67,1167.6 336.67x745.4; w4 716.33,1167.6 343.67x745.4
main window, tall, gaps, 5: w1 8,37 1052x1120.6; w2 8,1167.6 256x745.4; w3 278,1167.6 249x745.4; w4 541,1167.6 249x745.4; w5 804,1167.6 256x745.4
even split, wide, 1: w1 0,25 1920x1054
even split, wide, 2: w1 0,25 960x1054; w2 960,25 960x1054
even split, wide, 3: w1 0,25 640x1054; w2 640,25 640x1054; w3 1280,25 640x1054
even split, wide, 4: w1 0,25 480x1054; w2 480,25 480x1054; w3 960,25 480x1054; w4 1440,25 480x1054
even split, wide, 5: w1 0,25 384x1054; w2 384,25 384x1054; w3 768,25 384x1054; w4 1152,25 384x1054; w5 1536,25 384x1054
even split, wide, gaps, 1: w1 8,37 1892x1036
even split, wide, gaps, 2: w1 8,37 939x1036; w2 961,37 939x1036
even split, wide, gaps, 3: w1 8,37 623.67x1036; w2 645.67,37 616.67x1036; w3 1276.33,37 623.67x1036
even split, wide, gaps, 4: w1 8,37 466x1036; w2 488,37 459x1036; w3 961,37 459x1036; w4 1434,37 466x1036
even split, wide, gaps, 5: w1 8,37 371.4x1036; w2 393.4,37 364.4x1036; w3 771.8,37 364.4x1036; w4 1150.2,37 364.4x1036; w5 1528.6,37 371.4x1036
even split, tall, 1: w1 0,25 1080x1894
even split, tall, 2: w1 0,25 1080x947; w2 0,972 1080x947
even split, tall, 3: w1 0,25 1080x631.33; w2 0,656.33 1080x631.33; w3 0,1287.67 1080x631.33
even split, tall, 4: w1 0,25 1080x473.5; w2 0,498.5 1080x473.5; w3 0,972 1080x473.5; w4 0,1445.5 1080x473.5
even split, tall, 5: w1 0,25 1080x378.8; w2 0,403.8 1080x378.8; w3 0,782.6 1080x378.8; w4 0,1161.4 1080x378.8; w5 0,1540.2 1080x378.8
even split, tall, gaps, 1: w1 8,37 1052x1876
even split, tall, gaps, 2: w1 8,37 1052x933; w2 8,980 1052x933
even split, tall, gaps, 3: w1 8,37 1052x620.33; w2 8,667.33 1052x615.33; w3 8,1292.67 1052x620.33
even split, tall, gaps, 4: w1 8,37 1052x464; w2 8,511 1052x459; w3 8,980 1052x459; w4 8,1449 1052x464
even split, tall, gaps, 5: w1 8,37 1052x370.2; w2 8,417.2 1052x365.2; w3 8,792.4 1052x365.2; w4 8,1167.6 1052x365.2; w5 8,1542.8 1052x370.2
grid, wide, 1: w1 0,25 1920x1054
grid, wide, 2: w1 0,25 960x1054; w2 960,25 960x1054
grid, wide, 3: w1 0,25 960x527; w2 960,25 960x527; w3 0,552 1920x527
grid, wide, 4: w1 0,25 960x527; w2 960,25 960x527; w3 0,552 960x527; w4 960,552 960x527
grid, wide, 5: w1 0,25 640x527; w2 640,25 640x527; w3 1280,25 640x527; w4 0,552 960x527; w5 960,552 960x527
grid, wide, gaps, 1: w1 8,37 1892x1036
grid, wide, gaps, 2: w1 8,37 939x1036; w2 961,37 939x1036
grid, wide, gaps, 3: w1 8,37 939x513; w2 961,37 939x513; w3 8,560 1892x513
grid, wide, gaps, 4: w1 8,37 939x513; w2 961,37 939x513; w3 8,560 939x513; w4 961,560 939x513
grid, wide, gaps, 5: w1 8,37 623.67x513; w2 645.67,37 616.67x513; w3 1276.33,37 623.67x513; w4 8,560 939x513; w5 961,560 939x513
grid, tall, 1: w1 0,25 1080x1894
grid, tall, 2: w1 0,25 1080x947; w2 0,972 1080x947
grid, tall, 3: w1 0,25 540x947; w2 0,972 540x947; w3 540,25 540x1894
grid, tall, 4: w1 0,25 540x947; w2 0,972 540x947; w3 540,25 540x947; w4 540,972 540x947
grid, tall, 5: w1 0,25 540x631.33; w2 0,656.33 540x631.33; w3 0,1287.67 540x631.33; w4 540,25 540x947; w5 540,972 540x947
grid, tall, gaps, 1: w1 8,37 1052x1876
grid, tall, gaps, 2: w1 8,37 1052x933; w2 8,980 1052x933
grid, tall, gaps, 3: w1 8,37 519x933; w2 8,980 519x933; w3 541,37 519x1876
grid, tall, gaps, 4: w1 8,37 519x933; w2 8,980 519x933; w3 541,37 519x933; w4 541,980 519x933
grid, tall, gaps, 5: w1 8,37 519x620.33; w2 8,667.33 519x615.33; w3 8,1292.67 519x620.33; w4 541,37 519x933; w5 541,980 519x933
centered main, wide, 1: w1 0,25 1920x1054
centered main, wide, 2: w1 0,25 1152x1054; w2 1152,25 768x1054
centered main, wide, 3: w1 480,25 960x1054; w2 1440,25 480x1054; w3 0,25 480x1054
centered main, wide, 4: w1 480,25 960x1054; w2 1440,25 480x527; w3 1440,552 480x527; w4 0,25 480x1054
centered main, wide, 5: w1 480,25 960x1054; w2 1440,25 480x527; w3 1440,552 480x527; w4 0,25 480x527; w5 0,552 480x527
centered main, wide, gaps, 1: w1 8,37 1892x1036
centered main, wide, gaps, 2: w1 8,37 1128.2x1036; w2 1150.2,37 749.8x1036
centered main, wide, gaps, 3: w1 488,37 932x1036; w2 1434,37 466x1036; w3 8,37 466x1036
centered main, wide, gaps, 4: w1 488,37 932x1036; w2 1434,37 466x513; w3 1434,560 466x513; w4 8,37 466x1036
centered main, wide, gaps, 5: w1 488,37 932x1036; w2 1434,37 466x513; w3 1434,560 466x513; w4 8,37 466x513; w5 8,560 466x513
centered main, tall, 1: w1 0,25 1080x1894
centered main, tall, 2: w1 0,25 1080x1136.4; w2 0,1161.4 1080x757.6
centered main, tall, 3: w1 0,498.5 1080x947; w2 0,1445.5 1080x473.5; w3 0,25 1080x473.5
centered main, tall, 4: w1 0,498.5 1080x947; w2 0,1445.5 540x473.5; w3 540,1445.5 540x473.5; w4 0,25 1080x473.5
centered main, tall, 5: w1 0,498.5 1080x947; w2 0,1445.5 540x473.5; w3 540,1445.5 540x473.5; w4 0,25 540x473.5; w5 540,25 540x473.5
centered main, tall, gaps, 1: w1 8,37 1052x1876
centered main, tall, gaps, 2: w1 8,37 1052x1120.6; w2 8,1167.6 1052x745.4
centered main, tall, gaps, 3: w1 8,511 1052x928; w2 8,1449 1052x464; w3 8,37 1052x464
centered main, tall, gaps, 4: w1 8,511 1052x928; w2 8,1449 519x464; w3 541,1449 519x464; w4 8,37 1052x464
centered main, tall, gaps, 5: w1 8,511 1052x928; w2 8,1449 519x464; w3 541,1449 519x464; w4 8,37 519x464; w5 541,37 519x464
fixed columns, wide, gaps, 4: w1 8,37 466x1036; w2 488,37 459x1036; w3 961,37 459x1036; w4 1434,37 466x1036
fixed columns, tall, gaps, 4: w1 8,37 256x1876; w2 278,37 249x1876; w3 541,37 249x1876; w4 804,37 256x1876
fixed rows, wide, gaps, 4: w1 8,37 1892x254; w2 8,301 1892x249; w3 8,560 1892x249; w4 8,819 1892x254
fixed rows, tall, gaps, 4: w1 8,37 1052x464; w2 8,511 1052x459; w3 8,980 1052x459; w4 8,1449 1052x464
fixed main left, wide, gaps, 4: w1 8,37 1128.2x1036; w2 1150.2,37 749.8x340.33; w3 1150.2,387.33 749.8x335.33; w4 1150.2,732.67 749.8x340.33
fixed main left, tall, gaps, 4: w1 8,37 624.2x1876; w2 646.2,37 413.8x620.33; w3 646.2,667.33 413.8x615.33; w4 646.2,1292.67 413.8x620.33
fixed main top, wide, gaps, 4: w1 8,37 1892x616.6; w2 8,663.6 623.67x409.4; w3 645.67,663.6 616.67x409.4; w4 1276.33,663.6 623.67x409.4
fixed main top, tall, gaps, 4: w1 8,37 1052x1120.6; w2 8,1167.6 343.67x745.4; w3 365.67,1167.6 336.67x745.4; w4 716.33,1167.6 343.67x745.4
fixed grid across, wide, gaps, 4: w1 8,37 939x513; w2 961,37 939x513; w3 8,560 939x513; w4 961,560 939x513
fixed grid across, tall, gaps, 4: w1 8,37 519x933; w2 541,37 519x933; w3 8,980 519x933; w4 541,980 519x933
fixed grid stacked, wide, gaps, 4: w1 8,37 939x513; w2 8,560 939x513; w3 961,37 939x513; w4 961,560 939x513
fixed grid stacked, tall, gaps, 4: w1 8,37 519x933; w2 8,980 519x933; w3 541,37 519x933; w4 541,980 519x933
fixed centered across, wide, gaps, 4: w1 488,37 932x1036; w2 1434,37 466x513; w3 1434,560 466x513; w4 8,37 466x1036
fixed centered across, tall, gaps, 4: w1 278,37 512x1876; w2 804,37 256x933; w3 804,980 256x933; w4 8,37 256x1876
fixed centered stacked, wide, gaps, 4: w1 8,301 1892x508; w2 8,819 939x254; w3 961,819 939x254; w4 8,37 1892x254
fixed centered stacked, tall, gaps, 4: w1 8,511 1052x928; w2 8,1449 519x464; w3 541,1449 519x464; w4 8,37 1052x464
fixed maximize, wide, gaps, 4: w1 8,37 1862x1036; w2 38,37 1832x1036; w3 68,37 1832x1036; w4 38,37 1862x1036
fixed maximize, tall, gaps, 4: w1 8,37 1022x1876; w2 38,37 992x1876; w3 68,37 992x1876; w4 38,37 1022x1876
custom slots, wide, gaps, 2: w1 8,37 939x1036; w2 961,37 939x1036
custom slots, wide, gaps, 3: w1 8,37 560.6x1036; w2 582.6,37 1317.4x409.4; w3 582.6,456.4 1317.4x616.6
custom slots, wide, gaps, 5: w1 8,37 560.6x1036; w2 582.6,37 1317.4x409.4; w3 582.6,456.4 1317.4x197.2; w4 582.6,663.6 1317.4x197.2; w5 582.6,870.8 1317.4x202.2
custom slots, tall, gaps, 2: w1 8,37 1052x933; w2 8,980 1052x933
custom slots, tall, gaps, 3: w1 8,37 308.6x1876; w2 330.6,37 729.4x745.4; w3 330.6,792.4 729.4x1120.6
custom slots, tall, gaps, 5: w1 8,37 308.6x1876; w2 330.6,37 729.4x745.4; w3 330.6,792.4 729.4x365.2; w4 330.6,1167.6 729.4x365.2; w5 330.6,1542.8 729.4x370.2
custom columns, wide, gaps, 2: w1 8,37 623.67x1036; w2 645.67,37 1254.33x1036
custom columns, wide, gaps, 3: w1 8,37 466x1036; w2 488,37 932x1036; w3 1434,37 466x1036
custom columns, wide, gaps, 5: w1 8,37 466x1036; w2 488,37 932x1036; w3 1434,37 466x340.33; w4 1434,387.33 466x335.33; w5 1434,732.67 466x340.33
custom columns, tall, gaps, 2: w1 8,37 343.67x1876; w2 365.67,37 694.33x1876
custom columns, tall, gaps, 3: w1 8,37 256x1876; w2 278,37 512x1876; w3 804,37 256x1876
custom columns, tall, gaps, 5: w1 8,37 256x1876; w2 278,37 512x1876; w3 804,37 256x620.33; w4 804,667.33 256x615.33; w5 804,1292.67 256x620.33
free nested, wide, gaps: w1 8,37 939x1036; w2 961,37 939x513.5; w3 961,560.5 909x512.5; w4 991,560.5 879x512.5; w5 991,560.5 909x512.5
free resized, wide, gaps: w1 8,37 563.67x1036; w2 585.67,37 736.67x1036; w3 1336.33,37 563.67x1036
main window resized, wide, gaps: w1 8,37 1278.2x1036; w2 1300.2,37 599.8x340.33; w3 1300.2,387.33 599.8x335.33; w4 1300.2,732.67 599.8x340.33
free nested, tall, gaps: w1 8,37 1052x933; w2 8,980 519.5x933; w3 541.5,980 518.5x903; w4 541.5,1010 518.5x873; w5 541.5,1010 518.5x903
free resized, tall, gaps: w1 8,37 1052x560.33; w2 8,607.33 1052x735.33; w3 8,1352.67 1052x560.33
main window resized, tall, gaps: w1 8,37 1052x1270.6; w2 8,1317.6 343.67x595.4; w3 365.67,1317.6 336.67x595.4; w4 716.33,1317.6 343.67x595.4
fullscreen, wide, gaps: w1 8,37 1128.2x1036; w2 8,37 1892x1037; w3 1150.2,560 749.8x513
fullscreen without outer gaps, wide, gaps: w1 8,37 1128.2x1036; w2 0,25 1920x1055; w3 1150.2,560 749.8x513
fullscreen ended by another window, wide, gaps: w1 8,37 1128.2x1036; w2 1150.2,37 749.8x513; w3 1150.2,560 749.8x513
fullscreen coming back, wide, gaps: w1 8,37 1128.2x1036; w2 8,37 1892x1037; w3 1150.2,560 749.8x513
fullscreen, tall, gaps: w1 8,37 1052x1120.6; w2 8,37 1052x1877; w3 541,1167.6 519x745.4
fullscreen without outer gaps, tall, gaps: w1 8,37 1052x1120.6; w2 0,25 1080x1895; w3 541,1167.6 519x745.4
fullscreen ended by another window, tall, gaps: w1 8,37 1052x1120.6; w2 8,1167.6 519x745.4; w3 541,1167.6 519x745.4
fullscreen coming back, tall, gaps: w1 8,37 1052x1120.6; w2 8,37 1052x1877; w3 541,1167.6 519x745.4
free windows that stay, wide: a stays; b stays
free windows coming back, wide: a 100,100; b 1220,580; c 1919,1079
free window over a layout coming back, tall, gaps: free 200,900; w1 8,37 1052x1120.6; w2 8,1167.6 519x745.4; w3 541,1167.6 519x745.4
free window on the wrong display, two displays: away 2190,223.81; home stays
free window moved to a hidden workspace, two displays: a 2190,237.44
a free window that was floated from a layout, wide, gaps: w1 8,37 1128.2x1036; w2 stays; w3 1150.2,37 749.8x513; w4 1150.2,560 749.8x513
two displays, side by side: a1 0,25 1152x1054; a2 1152,25 768x527; a3 1152,552 768x527; b1 1920,25 800x437; b2 2720,25 800x437; b3 1920,462 1600x437; free stays
two displays, side by side, gaps: a1 8,37 1128.2x1036; a2 1150.2,37 749.8x513; a3 1150.2,560 749.8x513; b1 1928,37 779x423; b2 2721,37 779x423; b3 1928,470 1572x423; free stays
a workspace moved to the other display, side by side: a1 1920,25 992x874; a2 2912,25 608x437; a3 2912,462 608x437
the second display was removed, side by side: a1 0,25 1152x1054; a2 1152,25 768x1054; b1 1919,1079; b2 1919,1079
two displays, wide and tall: a1 0,25 1152x1054; a2 1152,25 768x527; a3 1152,552 768x527; b1 1920,-342 540x947; b2 1920,605 540x947; b3 2460,-342 540x1894; free stays
two displays, wide and tall, gaps: a1 8,37 1128.2x1036; a2 1150.2,37 749.8x513; a3 1150.2,560 749.8x513; b1 1928,-330 519x933; b2 1928,613 519x933; b3 2461,-330 519x1876; free stays
a workspace moved to the other display, wide and tall: a1 1920,-342 1080x1136.4; a2 1920,794.4 540x757.6; a3 2460,794.4 540x757.6
the second display was removed, wide and tall: a1 0,25 1152x1054; a2 1152,25 768x1054; b1 1919,1079; b2 1919,1079
parked, wide: hidden 1919,1079; hiddenFree 1919,1079; shown1 0,25 1152x1054; shown2 1152,25 768x1054
parked, tall: hidden 1079,1919; hiddenFree 1079,1919; shown1 0,25 1080x1136.4; shown2 0,1161.4 1080x757.6
parked, Dock left: hidden 1919,1079; hiddenFree 1919,1079; shown1 80,25 1104x1054; shown2 1184,25 736x1054
parked, Dock right: hidden 1839,1079; hiddenFree 1839,1079; shown1 0,25 1104x1054; shown2 1104,25 736x1054
parked, Dock bottom: hidden 1919,999; hiddenFree 1919,999; shown1 0,25 1152x974; shown2 1152,25 768x974
parked, side by side: hidden 1919,1079; hiddenFree 1919,1079; hiddenThere 3519,899; shown1 0,25 1152x1054; shown2 1152,25 768x1054
parked, wide and tall: hidden -1919,1079; hiddenFree -599,1079; hiddenThere 2999,1552; shown1 0,25 1152x1054; shown2 1152,25 768x1054
parked, one above the other: hidden 1919,1079; hiddenFree 1919,1079; hiddenThere 1711,2061; shown1 0,25 1152x1054; shown2 1152,25 768x1054
paused shows everything, wide: a1 0,25 1152x1054; a2 1152,25 768x1054; b1 0,25 960x1054; b2 960,25 960x1054; free 300,300
"""
