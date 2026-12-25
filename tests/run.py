# Run a standalone Lua 5.4 test with its system shared library, no game required.
import ctypes as c
from pathlib import Path
import os
os.chdir(Path(__file__).resolve().parent.parent)
L=c.CDLL('liblua5.4.so.0')
L.luaL_newstate.restype=c.c_void_p
L.luaL_openlibs.argtypes=[c.c_void_p]
L.luaL_loadfilex.argtypes=[c.c_void_p,c.c_char_p,c.c_char_p]
L.lua_pcallk.argtypes=[c.c_void_p,c.c_int,c.c_int,c.c_int,c.c_longlong,c.c_void_p]
L.lua_tolstring.argtypes=[c.c_void_p,c.c_int,c.c_void_p]
L.lua_tolstring.restype=c.c_char_p
L.lua_close.argtypes=[c.c_void_p]
s=L.luaL_newstate()
try:
 L.luaL_openlibs(s)
 code=L.luaL_loadfilex(s,b'tests/test.lua',None) or L.lua_pcallk(s,0,-1,0,0,None)
 if code: raise RuntimeError(L.lua_tolstring(s,-1,None).decode())
finally: L.lua_close(s)
