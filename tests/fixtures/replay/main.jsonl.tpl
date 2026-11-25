{"type":"user","cwd":"@PROJ@","sessionId":"s1","message":{"content":"hi"}}
{"type":"assistant","cwd":"@PROJ@","sessionId":"s1","message":{"content":[{"type":"text","text":"ok"},{"type":"tool_use","name":"Bash","input":{"command":"echo hello"}}]}}
{"type":"assistant","cwd":"@PROJ@","sessionId":"s1","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"echo hello"}}]}}
{"type":"assistant","cwd":"@PROJ@/sub","sessionId":"s1","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"rm DENY x"}}]}}
{"type":"assistant","cwd":"@PROJ@","sessionId":"s1","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/etc/hosts"}}]}}
{this is not json
{"type":"assistant","cwd":"@PLAIN@","sessionId":"s1","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls plain"}}]}}
