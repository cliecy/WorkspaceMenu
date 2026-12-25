const {chromium}=require('playwright'),os=require('os');
exports.launch=o=>chromium.launch({executablePath:process.env.SHELL_BIN||os.homedir()+'/Library/Caches/ms-playwright/chromium_headless_shell-1254/chrome-headless-shell-mac-arm64/chrome-headless-shell',args:['--force-color-profile=srgb','--font-render-hinting=none','--hide-scrollbars','--disable-lcd-text'],...o});
