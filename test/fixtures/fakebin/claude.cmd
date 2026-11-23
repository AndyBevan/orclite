@echo off
rem Fake claude. If FAKE_CLAUDE_LOG is set, every call is appended to that file. If FAKE_CLAUDE_FAIL is set, every call except "agents" prints a failure and exits 7 (only calls to the command named in FAKE_CLAUDE_FAIL_ONLY, if that is set).
rem If FAKE_AGENTS_FAIL is set, "agents" prints a failure and exits 6. Otherwise "agents" lists no sessions, or one named %FAKE_SESSION% (state %FAKE_STATE%, default idle) if that is set, or just prints %FAKE_AGENTS_OUT% if that is set. Anything else reports a background session.
if defined FAKE_CLAUDE_LOG >>"%FAKE_CLAUDE_LOG%" echo %*
if "%1"=="agents" goto agents
if defined FAKE_CLAUDE_FAIL if not defined FAKE_CLAUDE_FAIL_ONLY echo simulated native failure& exit /b 7
if defined FAKE_CLAUDE_FAIL if "%1"=="%FAKE_CLAUDE_FAIL_ONLY%" echo simulated native failure& exit /b 7
echo backgrounded fake session
exit /b 0
:agents
if defined FAKE_AGENTS_FAIL echo simulated agents failure 1>&2& exit /b 6
if defined FAKE_AGENTS_OUT echo %FAKE_AGENTS_OUT%& exit /b 0
if not defined FAKE_STATE set FAKE_STATE=idle
if defined FAKE_SESSION echo [{"name":"%FAKE_SESSION%","sessionId":"1234567890abcdef","state":"%FAKE_STATE%"}]& exit /b 0
echo []
exit /b 0
