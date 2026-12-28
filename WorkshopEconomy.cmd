@echo off
setlocal
cd /d "%~dp0"
echo.
echo [TBG] Workshop Economy - static town/business atlas and profitability ledger
echo Usage examples:
echo   WorkshopEconomy.cmd
echo   WorkshopEconomy.cmd -Mode atlas
echo   WorkshopEconomy.cmd -Mode report
echo   WorkshopEconomy.cmd -Mode record -RecordPath observations.json
echo   WorkshopEconomy.cmd -Mode ingest
echo   WorkshopEconomy.cmd -Mode record -Town Sanala -Business Brewery -Iteration 1 -ProfitPerDay 180 -OutputQuantity 12 -SalesCount 2 -OutputPrice 50 -WarState none -Source operator_observation
echo   WorkshopEconomy.cmd -Mode record -Town Sanala -Business Brewery -Iteration 1 -DiscoveryOnly -WarState none -Source screenshot_observation
echo.
echo Read-only with respect to the game, saves, and console: no game input is sent.
echo Save impact: none. It reads installed Bannerlord XML and local ledger/report files only.
echo Atlas:  docs\evidence\economy\workshop-economy-atlas.json (and .md)
echo Ledger: docs\evidence\economy\workshop-profit-ledger.jsonl
echo Report: docs\evidence\economy\workshop-profitability-report.md
echo State:  docs\evidence\economy\workshop-economy-state.json (machine-readable, schema tbg.workshop-economy-state/v1)
echo Prices: docs\evidence\economy\goods-price-ledger.jsonl, goods-price-trends.json, goods-price-report.md (rule TBG-GOODS-PRICE-TREND-001)
echo ingest reads the mod watch log (BlacksmithGuild_WorkshopProfitLog.jsonl) and the goods price log (BlacksmithGuild_GoodsPriceLog.jsonl) and updates the ledgers, trend state, and reports.
echo In the native Bannerlord console: tbg.prices [item] for goods price trend and scarcity; tbg.economy for price phase plus top workshop purchase candidates.
echo A business is ranked as confirmed only after 3 distinct recorded output iterations.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\tbg\Invoke-TbgWorkshopEconomy.ps1" %*
set "TBG_EXIT=%ERRORLEVEL%"
echo.
if not "%TBG_EXIT%"=="0" echo [TBG] Workshop economy helper failed with exit code %TBG_EXIT%.
if not "%TBG_EXIT%"=="0" goto done
echo [TBG] Workshop economy helper finished with exit code 0.
:done
if /i not "%TBG_NO_PAUSE%"=="1" pause
exit /b %TBG_EXIT%
