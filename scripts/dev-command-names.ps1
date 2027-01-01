# Keep in sync with DevCommandRegistry.cs (C#).
function Get-DevCommandNames {
    return @(
        'ListScenarios',
        'ShowForgeStatus',
        'AdvanceOneDay',
        'ToggleFastForward',
        'ResumeCampaignClock',
        'FoundPlayerKingdom',
        'OperateAsKingdom',
        'RichPlayerEconomyTest',
        'RichSmithingProgressionTest',
        'AddSmithingXp',
        'AddSmithingFocus',
        'AddEnduranceAttribute',
        'GrantProgressionPoints',
        'RunNativeConsoleCommands',
        'ApplyTrainerLevers',
        'ShowTrainerLevers',
        'LevelTroopNow',
        'ShowTroopLevelingCandidates',
        'ApplyHeroNaming',
        'ShowHeroNaming',
        'TreasurySnapshotNow',
        'WorkshopProfitSnapshotNow',
        'GoodsPriceSnapshotNow',
        'RankForgeCandidates',
        'SetForgeCandidateSourceStub',
        'SetForgeCandidateSourceReal',
        'ShowForgeCandidateSource',
        'SetForgeDoctrineProfitForge',
        'SetForgeDoctrineRareMetalConservation',
        'SetForgeDoctrineCashCrisis',
        'ShowForgeDoctrine',
        'ProbeForgeRecipes',
        'ProbeSmithingAudit',
        'ProbeSmithingRefineApi',
        'RunSmithingAdvisoryNow',
        'SyncCompanionSmithingQueue',
        'ShowCompanionSmithingQueue',
        'RunSmithingSafeActionNow',
        'RunSmithingRestPlanNow',
        'RunBlacksmithAutomationNow',
        'PlanBlacksmithingNow',
        'RunBlacksmithingNow',
        'RunBlacksmithingLoopNow',
        'AbortBlacksmithingLoopNow',
        'MeasureStaminaRegenNow',
        'InspectCraftingOrdersNow',
        'CompleteDaggerOrderNow',
        'ResearchDaggerPartsNow',
        'RestoreHeroGoldNow',
        'ForgeNamedLadderNow',
        'RunKingdomTradeCircuitNow',
        'DispatchKingdomCaravansNow',
        'RunGuildLoopNow',
        'ShowCharacterDoctrine',
        'MarketSnapshotNow',
        'AnalyzeFood',
        'AnalyzeHorseMarket',
        'ShowHorseMarketIntel',
        'RankHorseMarketActions',
        'ApplyAutoCharacterBuild',
        'GenerateHeroGeneralConfigurations',
        'ApplyHeroGeneralConfiguration',
        'ApplyCompanionProgressionParity',
        'ApplyHeroArmorToParty',
        'AutoApplyHeroArmorOn',
        'AutoApplyHeroArmorOff',
        'SpawnDynastyHero',
        'SpawnDynastyFamily',
        'SpawnClanPatrol',
        'CreateFriendlyClan',
        'SaveDevStartSaveNow',
        'ReportSaveIdentityNow',
        'PrepareReloadCloseNow',
        'ShowAutoCharacterBuildProfiles',
        'ShowAutoCharacterBuildProfile',
        'SetAutoCharacterBuildForgeQuartermasterWarlord',
        'SetAutoCharacterBuildSmithEconomist',
        'SetAutoCharacterBuildKingdomFounder',
        'SetAutoCharacterBuildStewardSurgeonEngineer',
        'SetAutoCharacterBuildWarCaptain',
        'SetAutoCharacterBuildLightTouchVanillaPlus',
        'SetAutoCharacterBuildShadowTrader',
        'BuildCharacterChoiceCatalogNow',
        'GenerateCharacterBuildCandidatesNow',
        'SelectCharacterBuildBestNow',
        'RunCharacterVisibleReplayNow',
        'DumpCharacterBuildSnapshotNow',
        'ShowAutoTravelChoices',
        'AutoTravelToRecommended',
        'AutoTravelChoice1',
        'AutoTravelChoice2',
        'AutoTravelChoice3',
        'AutoTravelChoice4',
        'AutoTravelChoice5',
        'AnalyzeTavernHeroes',
        'ShowTavernHeroIntel',
        'ProbeTavernRecruitmentApi',
        'NavigateToSettlementTavernNow',
        'RecruitTavernHeroVisibleNow',
        'SetTavernHeroDoctrineSmithingCrew',
        'SetTavernHeroDoctrineScoutQuartermaster',
        'SetTavernHeroDoctrineCombatEscort',
        'AnalyzeCohesionOpportunities',
        'ShowCohesionPlan',
        'RunVisibleCohesionMoveNow',
        'AbortCohesionMoveNow',
        'SetCohesionDoctrineTradeForge',
        'SetCohesionDoctrineRelief',
        'SetCohesionDoctrineEscort',
        'SetCohesionDoctrineBanditSuppression',
        'AnalyzeMapTradeRouteSafety',
        'RunAutonomousVisibleTradeRouteNow',
        'AbortMapTradeRouteNow',
        'ShowMapTradeRouteStatus',
        'AnalyzeTacticalConvergence',
        'ShowTacticalConvergence',
        'RunForgeHandoffAfterTradeNow',
        'ProbeVanillaTradeExecutionNow',
        'ProbePackAnimalBuyNow',
        'ProbeFoodBuyNow',
        'ProbeWeaponSmeltNow',
        'RunWeaponSmeltNow',
        'RunAutonomousGuildLoopNow',
        'AbortAutonomousGuildLoopNow',
        'AnalyzeClanContext',
        'ShowClanContext',
        'AnalyzeNobleNetwork',
        'ShowNobleNetwork',
        'AnalyzeMarriageCandidates',
        'ShowCourtshipPlan',
        'AnalyzeClanRoles',
        'ProbeCourtshipApi',
        'AssistiveTownToTownProbe',
        'AssistiveLeaveTownAndTravel',
        'RunCampaignGovernorCycleNow',
        'ShowCampaignGovernorDecision',
        'PauseCampaignGovernorAutomation',
        'ResumeCampaignGovernorAutomation',
        'ShowEngineToggleState',
        'CycleEngineToggleMode',
        'SetEngineToggleManual',
        'SetEngineToggleHybrid',
        'SetEngineToggleAutomation',
        'ShowRuntimeRegentState',
        'ConveneRouteCouncil',
        'ShowRouteCouncil',
        'ScanHorseAtlas',
        'ShowHorseAtlas',
        'RankHorseDestinations',
        'AnalyzeHerdLedger',
        'ShowHerdLedger'
        # Dynamic prefix also accepted: AutoTravel:<town-or-village-name>
    )
}

function Test-Phase1TbgReady {
    param(
        [Parameter(Mandatory = $true)][string]$BannerlordRoot
    )

    $candidates = @(
        (Join-Path $BannerlordRoot 'BlacksmithGuild_Phase1.log'),
        (Join-Path $env:USERPROFILE 'Documents\Mount and Blade II Bannerlord\BlacksmithGuild_Phase1.log')
    )

    $readyPrefix = "Blacksmith Guild $([char]0x2014) Ready:"

    foreach ($logPath in $candidates) {
        if (-not (Test-Path -LiteralPath $logPath)) {
            continue
        }

        $tail = Get-Content -LiteralPath $logPath -Tail 25000 -ErrorAction SilentlyContinue
        foreach ($line in $tail) {
            if ($line -match 'TBG READY' -or
                $line -match ([regex]::Escape($readyPrefix)) -or
                $line -match '\[TBG MAPREADY\] immediate hooks complete' -or
                $line -match 'map_ready.*PASS') {
                return $true
            }
        }
    }

    return $false
}
