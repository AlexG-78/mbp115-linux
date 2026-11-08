// MacBook Pro Setup: gjs -m main.js [--resume]   (setup.sh --gui starts it; --resume after the restart)
import System from 'system';

import {App} from './app.js';

await new App(System.programArgs.includes('--resume')).runAsync([System.programInvocationName]);
