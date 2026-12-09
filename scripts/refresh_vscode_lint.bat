@echo off
cd /d "%~dp0.."
echo Recompiling game_pkg.sv for VS Code xvlog linter...
call xvlog --sv --work game_lib final.srcs/sources_1/new/pkg/game_pkg.sv
call xvlog --sv final.srcs/sources_1/new/pkg/game_pkg.sv
echo Done! Save any open .sv file in VS Code to refresh lint diagnostics.
