# Pure analysis of captured Bannerlord character rules. No game, process, save, or network access.
# Every reward, unlock and skill ceiling comes from BlacksmithGuild_CharacterRules.json, written by the running game.

function Get-TbgMapValue {
    param([object]$Map, [string]$Name)
    if ($null -eq $Map) { return 0 }
    $property = $Map.PSObject.Properties[$Name]
    if ($null -eq $property) { return 0 }
    return [int]$property.Value
}

function Assert-TbgCharacterRules {
    param([Parameter(Mandatory = $true)][object]$Rules)

    if ($Rules.schema -ne 'tbg.character-rules.v1') { throw "Unexpected rules schema: $($Rules.schema)" }
    if (-not $Rules.complete) { throw "Rules capture is incomplete: $(@($Rules.errors) -join '; ')" }
    # Attach captures skip the family probe: the player already picked a family.
    if ($Rules.attach -ne $true -and @($Rules.families).Count -eq 0) { throw 'Rules capture has no families.' }

    $rewarded = 0
    foreach ($menu in @($Rules.menus)) {
        foreach ($option in @($menu.options)) {
            if (@($option.skills).Count -gt 0 -and $option.focus -gt 0 -and $option.attribute) { $rewarded++ }
        }
    }
    if ($rewarded -eq 0) { throw 'Rules capture has no option rewards. This is the blank-catalog fault; do not analyze it.' }

    $working = @($Rules.skills | Where-Object {
            $top = @($_.ceilings)[-1]
            @($top)[-1] -gt 0
        })
    if ($working.Count -eq 0) { throw 'Rules capture has no usable skill ceilings.' }
}

function Get-TbgMenuOrder {
    param([object]$Rules)

    $byInput = @{}
    foreach ($menu in @($Rules.menus)) { $byInput[[string]$menu.inputMenuId] = $menu }
    $familyIds = @($Rules.families | ForEach-Object { $_.optionId })
    $current = @($Rules.menus | Where-Object { @($_.options | Where-Object { $familyIds -contains $_.id }).Count -gt 0 }) | Select-Object -First 1
    if (-not $current) { throw 'Family menu not found.' }

    $ordered = @($current)
    $seen = @{ ([string]$current.id) = $true }
    while ($true) {
        $next = @($Rules.menus | Where-Object { $_.id -eq $current.outputMenuId }) | Select-Object -First 1
        if (-not $next) { $next = $byInput[[string]$current.id] }
        if (-not $next -or $seen.ContainsKey([string]$next.id)) { break }
        $seen[[string]$next.id] = $true
        $ordered += $next
        $current = $next
    }
    return , $ordered
}

# Works out the character a route produces, before any free points are spent.
function Get-TbgRouteOutcome {
    param([object]$Rules, [string[]]$OptionIds)

    $attributes = @{}
    foreach ($p in $Rules.baseline.attributes.PSObject.Properties) { $attributes[$p.Name] = [int]$p.Value }
    $focus = @{}
    foreach ($p in $Rules.baseline.focus.PSObject.Properties) { $focus[$p.Name] = [int]$p.Value }
    $skills = @{}
    foreach ($p in $Rules.baseline.skills.PSObject.Properties) { $skills[$p.Name] = [int]$p.Value }
    $unspentFocus = [int]$Rules.baseline.unspentFocus
    $unspentAttributes = [int]$Rules.baseline.unspentAttributes

    foreach ($id in $OptionIds) {
        $option = @($Rules.menus | ForEach-Object { $_.options } | Where-Object { $_.id -eq $id }) | Select-Object -First 1
        if (-not $option) { throw "Unknown option: $id" }
        foreach ($skill in @($option.skills)) {
            $focus[$skill] = [int]$focus[$skill] + [int]$option.focus
            $skills[$skill] = [int]$skills[$skill] + [int]$option.skillLevels
        }
        if ($option.attribute) {
            $attributes[$option.attribute] = [int]$attributes[$option.attribute] + [int]$option.attributeLevels
        }
        $unspentFocus += [int]$option.unspentFocus
        $unspentAttributes += [int]$option.unspentAttributes
    }

    return @{
        attributes = $attributes; focus = $focus; skills = $skills
        unspentFocus = $unspentFocus; unspentAttributes = $unspentAttributes
    }
}

# Difference between the finished character in the game and the predicted one. All zeros means an exact match.
# A constant difference (for example a culture bonus) must repeat on a second, different route to be accepted.
function Get-TbgOutcomeOffset {
    param([object]$Rules, [object]$Observed)

    $predicted = Get-TbgRouteOutcome -Rules $Rules -OptionIds @($Observed.route | ForEach-Object { $_.optionId })
    $offset = [ordered]@{}
    foreach ($kind in @('attributes', 'focus', 'skills')) {
        foreach ($p in $Observed.hero.$kind.PSObject.Properties) {
            $delta = [int]$p.Value - [int]$predicted[$kind][$p.Name]
            if ($delta -ne 0) { $offset["$kind.$($p.Name)"] = $delta }
        }
    }
    $offset['unspentFocus'] = [int]$Observed.hero.unspentFocus - $predicted.unspentFocus
    $offset['unspentAttributes'] = [int]$Observed.hero.unspentAttributes - $predicted.unspentAttributes
    return $offset
}

# The menus the game really offered must match what the family probe said it would offer.
function Test-TbgProbeMatchesVisits {
    param([object]$Rules, [object]$Observed)

    $problems = @()
    $chosen = @($Observed.route | ForEach-Object { $_.optionId })
    $family = @($Rules.families | Where-Object { $chosen -contains $_.optionId }) | Select-Object -First 1
    if (-not $family) { return @('no captured family matches the played route') }
    foreach ($visit in @($Observed.visits)) {
        $probe = $family.offered.PSObject.Properties[$visit.menuId]
        if (-not $probe) { continue }
        $expected = @($probe.Value | Sort-Object) -join ','
        $actual = @($visit.offered | Sort-Object) -join ','
        if ($expected -ne $actual) { $problems += "$($visit.menuId): predicted [$expected], offered [$actual]" }
    }
    return $problems
}

# Lowest number of levels after creation at which every target skill level can be reached.
function Get-TbgTargetPlan {
    param(
        [object]$Rules,
        [hashtable]$SkillIndex,
        [object[]]$Targets,
        [hashtable]$Outcome
    )

    $maxAttribute = [int]$Rules.model.maxAttribute
    $maxFocus = [int]$Rules.model.maxFocusPerSkill
    $perLevel = [int]$Rules.model.focusPointsPerLevel
    $levelsPerAttribute = [int]$Rules.model.levelsPerAttributePoint

    $groups = @{}
    foreach ($target in $Targets) {
        $attribute = [string]$SkillIndex[$target.skill].attributes[0]
        if (-not $groups.ContainsKey($attribute)) { $groups[$attribute] = @() }
        $groups[$attribute] += $target
    }

    # best[k] = cheapest focus cost using exactly k attribute points, with the choices that give it.
    $best = @{ 0 = @{ focus = 0; attributes = @{}; focusBySkill = @{} } }
    foreach ($attribute in $groups.Keys) {
        $start = [int]$Outcome.attributes[$attribute]
        $choices = @()
        for ($value = $start; $value -le $maxAttribute; $value++) {
            $cost = 0
            $bySkill = @{}
            $possible = $true
            foreach ($target in $groups[$attribute]) {
                $row = $SkillIndex[$target.skill].ceilings[$value]
                $have = [int]$Outcome.focus[$target.skill]
                $need = -1
                for ($f = $have; $f -le $maxFocus; $f++) {
                    if ([int]$row[$f] -ge [int]$target.level) { $need = $f; break }
                }
                if ($need -lt 0) { $possible = $false; break }
                $cost += $need - $have
                $bySkill[$target.skill] = $need
            }
            if ($possible) { $choices += @{ points = $value - $start; value = $value; focus = $cost; bySkill = $bySkill } }
        }
        if ($choices.Count -eq 0) { return $null }

        $nextBest = @{}
        foreach ($k in $best.Keys) {
            foreach ($choice in $choices) {
                $points = $k + $choice.points
                $total = $best[$k].focus + $choice.focus
                if (-not $nextBest.ContainsKey($points) -or $total -lt $nextBest[$points].focus) {
                    $attributeMap = $best[$k].attributes.Clone()
                    $attributeMap[$attribute] = $choice.value
                    $focusMap = $best[$k].focusBySkill.Clone()
                    foreach ($s in $choice.bySkill.Keys) { $focusMap[$s] = $choice.bySkill[$s] }
                    $nextBest[$points] = @{ focus = $total; attributes = $attributeMap; focusBySkill = $focusMap }
                }
            }
        }
        $best = $nextBest
    }

    $plan = $null
    foreach ($points in ($best.Keys | Sort-Object)) {
        $focusLevels = [math]::Ceiling([math]::Max(0, $best[$points].focus - $Outcome.unspentFocus) / [double]$perLevel)
        $attributeLevels = [math]::Max(0, $points - $Outcome.unspentAttributes) * $levelsPerAttribute
        $levels = [int][math]::Max($focusLevels, $attributeLevels)
        $spent = $points + $best[$points].focus
        if ($null -eq $plan -or $levels -lt $plan.levels -or ($levels -eq $plan.levels -and $spent -lt $plan.spent)) {
            $plan = @{
                levels = $levels; spent = $spent
                attributePoints = $points; focusPoints = $best[$points].focus
                attributes = $best[$points].attributes; focus = $best[$points].focusBySkill
            }
        }
    }
    return $plan
}

function Invoke-TbgCharacterBuildAnalysis {
    param(
        [Parameter(Mandatory = $true)][object]$Rules,
        [Parameter(Mandatory = $true)][object]$Goal,
        [object]$Offset,
        [int]$Top = 5
    )

    Assert-TbgCharacterRules -Rules $Rules
    $skillIndex = @{}
    foreach ($skill in @($Rules.skills)) { $skillIndex[[string]$skill.id] = $skill }
    $targets = @($Goal.targets)
    if ($targets.Count -eq 0) { throw 'Goal has no targets.' }
    foreach ($target in $targets) {
        if (-not $skillIndex.ContainsKey([string]$target.skill)) { throw "Unknown target skill: $($target.skill)" }
        if (@($skillIndex[[string]$target.skill].attributes).Count -ne 1) {
            throw "Target skill uses more than one attribute, which this analysis does not support: $($target.skill)"
        }
    }

    $menus = Get-TbgMenuOrder -Rules $Rules
    $optionIndex = @{}
    foreach ($menu in $menus) { foreach ($option in @($menu.options)) { $optionIndex[[string]$option.id] = $option } }
    $require = @($Goal.require | Where-Object { $_ })
    foreach ($id in $require) { if (-not $optionIndex.ContainsKey([string]$id)) { throw "Required option is not in the game: $id" } }

    $weights = @{}
    foreach ($target in $targets) { $weights[[string]$target.skill] = if ($target.weight) { [int]$target.weight } else { 1 } }

    # Expand menu by menu, merging routes that lead to the same relevant numbers, so the search stays exact and small.
    $targetSkills = @($targets | ForEach-Object { [string]$_.skill })
    $targetAttributes = @($targetSkills | ForEach-Object { [string]$skillIndex[$_].attributes[0] } | Select-Object -Unique)
    $cache = @{}
    $results = @()
    foreach ($family in @($Rules.families)) {
        $required0 = @($menus[0].options | ForEach-Object { $_.id } | Where-Object { $require -contains $_ })
        if ($required0.Count -gt 0 -and $required0 -notcontains $family.optionId) { continue }

        $states = @{ '' = @{ route = @([string]$family.optionId) } }
        for ($m = 1; $m -lt $menus.Count; $m++) {
            $menuId = [string]$menus[$m].id
            $offered = @($family.offered.PSObject.Properties[$menuId].Value)
            $required = @($menus[$m].options | ForEach-Object { $_.id } | Where-Object { $require -contains $_ })
            if ($required.Count -gt 0) { $offered = @($offered | Where-Object { $required -contains $_ }) }

            $expanded = @{}
            foreach ($state in $states.Values) {
                foreach ($optionId in $offered) {
                    $route = @($state.route) + [string]$optionId
                    $sum = @{}
                    foreach ($id in $route) {
                        $option = $optionIndex[$id]
                        foreach ($s in @($option.skills)) { if ($targetSkills -contains $s) { $sum["f.$s"] = [int]$sum["f.$s"] + [int]$option.focus } }
                        if ($option.attribute -and $targetAttributes -contains $option.attribute) {
                            $sum["a.$($option.attribute)"] = [int]$sum["a.$($option.attribute)"] + [int]$option.attributeLevels
                        }
                        $sum['uf'] = [int]$sum['uf'] + [int]$option.unspentFocus
                        $sum['ua'] = [int]$sum['ua'] + [int]$option.unspentAttributes
                    }
                    $key = (@($sum.Keys | Sort-Object | ForEach-Object { "$_=$($sum[$_])" }) -join ';')
                    if (-not $expanded.ContainsKey($key) -or
                        [string]::CompareOrdinal(($route -join '>'), ($expanded[$key].route -join '>')) -lt 0) {
                        $expanded[$key] = @{ route = $route }
                    }
                }
            }
            $states = $expanded
        }

        foreach ($key in $states.Keys) {
            if (-not $cache.ContainsKey($key)) {
                $outcome = Get-TbgRouteOutcome -Rules $Rules -OptionIds $states[$key].route
                if ($Offset) {
                    $outcome.unspentFocus += [int]$Offset['unspentFocus']
                    $outcome.unspentAttributes += [int]$Offset['unspentAttributes']
                    foreach ($name in $Offset.Keys) {
                        if ($name -match '^(attributes|focus|skills)\.(.+)$') { $outcome[$Matches[1]][$Matches[2]] = [int]$outcome[$Matches[1]][$Matches[2]] + [int]$Offset[$name] }
                    }
                }
                $cache[$key] = @{ outcome = $outcome; plan = Get-TbgTargetPlan -Rules $Rules -SkillIndex $skillIndex -Targets $targets -Outcome $outcome }
            }
            $entry = $cache[$key]
            if (-not $entry.plan) { continue }
            $early = 0
            foreach ($s in $targetSkills) { $early += $weights[$s] * [int]$entry.outcome.focus[$s] }
            $results += [pscustomobject]@{
                levelsAfterCreation = $entry.plan.levels
                pointsNeeded = $entry.plan.spent
                weightedStartingFocus = $early
                route = $states[$key].route
                outcome = $entry.outcome
                plan = $entry.plan
            }
        }
    }

    if ($results.Count -eq 0) { throw 'No route can reach every target. Lower a target or relax a required option.' }
    return @($results | Sort-Object levelsAfterCreation, pointsNeeded, @{ Expression = 'weightedStartingFocus'; Descending = $true }, @{ Expression = { $_.route -join '>' } } | Select-Object -First $Top)
}

# Menu chain that starts at the given menu and follows each menu's output menu.
function Get-TbgMenuOrderFrom {
    param([object]$Rules, [string]$MenuId)

    $byInput = @{}
    foreach ($menu in @($Rules.menus)) { $byInput[[string]$menu.inputMenuId] = $menu }
    $current = @($Rules.menus | Where-Object { $_.id -eq $MenuId }) | Select-Object -First 1
    if (-not $current) { throw "Menu not found in the captured rules: $MenuId" }

    $ordered = @()
    $seen = @{}
    while ($current -and -not $seen.ContainsKey([string]$current.id)) {
        $seen[[string]$current.id] = $true
        $ordered += $current
        $next = @($Rules.menus | Where-Object { $_.id -eq $current.outputMenuId }) | Select-Object -First 1
        if (-not $next) { $next = $byInput[[string]$current.id] }
        $current = $next
    }
    return , $ordered
}

# Best remaining picks for a character creation that is already under way.
# Picked = options already chosen in earlier menus. Offered = options the game shows at the current menu.
# Later menus are assumed to offer their whole option list; the mod checks each pick against the real menu.
function Get-TbgAttachRoutePlan {
    param(
        [Parameter(Mandatory = $true)][object]$Rules,
        [Parameter(Mandatory = $true)][object]$Goal,
        [string[]]$Picked = @(),
        [Parameter(Mandatory = $true)][string]$CurrentMenuId,
        [string[]]$Offered = @(),
        [object]$Offset,
        [int]$Top = 5
    )

    Assert-TbgCharacterRules -Rules $Rules
    $skillIndex = @{}
    foreach ($skill in @($Rules.skills)) { $skillIndex[[string]$skill.id] = $skill }
    $targets = @($Goal.targets)
    if ($targets.Count -eq 0) { throw 'Goal has no targets.' }
    foreach ($target in $targets) {
        if (-not $skillIndex.ContainsKey([string]$target.skill)) { throw "Unknown target skill: $($target.skill)" }
        if (@($skillIndex[[string]$target.skill].attributes).Count -ne 1) {
            throw "Target skill uses more than one attribute, which this analysis does not support: $($target.skill)"
        }
    }

    $menus = Get-TbgMenuOrderFrom -Rules $Rules -MenuId $CurrentMenuId
    $optionIndex = @{}
    foreach ($menu in @($Rules.menus)) { foreach ($option in @($menu.options)) { $optionIndex[[string]$option.id] = $option } }
    $picked = @($Picked | Where-Object { $_ })
    foreach ($id in $picked) { if (-not $optionIndex.ContainsKey([string]$id)) { throw "Picked option is not in the game: $id" } }
    $require = @($Goal.require | Where-Object { $_ })
    foreach ($id in $require) { if (-not $optionIndex.ContainsKey([string]$id)) { throw "Required option is not in the game: $id" } }

    $weights = @{}
    foreach ($target in $targets) { $weights[[string]$target.skill] = if ($target.weight) { [int]$target.weight } else { 1 } }
    $targetSkills = @($targets | ForEach-Object { [string]$_.skill })
    $targetAttributes = @($targetSkills | ForEach-Object { [string]$skillIndex[$_].attributes[0] } | Select-Object -Unique)

    $states = @{ '' = @{ route = $picked } }
    for ($m = 0; $m -lt $menus.Count; $m++) {
        $menu = $menus[$m]
        $menuOptionIds = @($menu.options | ForEach-Object { [string]$_.id })
        $allowed = $menuOptionIds
        if ($m -eq 0) {
            $offeredIds = @($Offered | Where-Object { $_ })
            if ($offeredIds.Count -gt 0) {
                $allowed = @($offeredIds | Where-Object { $menuOptionIds -contains $_ })
                if ($allowed.Count -eq 0) { throw "None of the offered options at $($menu.id) is in the captured rules." }
            }
        }
        $requiredHere = @($menuOptionIds | Where-Object { $require -contains $_ })
        if ($requiredHere.Count -gt 0) { $allowed = @($allowed | Where-Object { $requiredHere -contains $_ }) }
        if ($allowed.Count -eq 0) { throw "No option at $($menu.id) can still meet the goal's required picks." }

        $expanded = @{}
        foreach ($state in $states.Values) {
            foreach ($optionId in $allowed) {
                if (@($state.route) -contains $optionId) { continue }
                $route = @($state.route) + [string]$optionId
                $sum = @{}
                foreach ($id in $route) {
                    $option = $optionIndex[$id]
                    foreach ($s in @($option.skills)) { if ($targetSkills -contains $s) { $sum["f.$s"] = [int]$sum["f.$s"] + [int]$option.focus } }
                    if ($option.attribute -and $targetAttributes -contains $option.attribute) {
                        $sum["a.$($option.attribute)"] = [int]$sum["a.$($option.attribute)"] + [int]$option.attributeLevels
                    }
                    $sum['uf'] = [int]$sum['uf'] + [int]$option.unspentFocus
                    $sum['ua'] = [int]$sum['ua'] + [int]$option.unspentAttributes
                }
                $key = (@($sum.Keys | Sort-Object | ForEach-Object { "$_=$($sum[$_])" }) -join ';')
                if (-not $expanded.ContainsKey($key) -or
                    [string]::CompareOrdinal(($route -join '>'), ($expanded[$key].route -join '>')) -lt 0) {
                    $expanded[$key] = @{ route = $route }
                }
            }
        }
        if ($expanded.Count -eq 0) { throw "No route from $($menu.id) can reach every target. Lower a target or relax a required pick." }
        $states = $expanded
    }

    $results = @()
    foreach ($state in $states.Values) {
        $route = @($state.route)
        $missing = @($require | Where-Object { $route -notcontains $_ })
        if ($missing.Count -gt 0) { continue }
        $outcome = Get-TbgRouteOutcome -Rules $Rules -OptionIds $route
        if ($Offset) {
            $outcome.unspentFocus += [int]$Offset['unspentFocus']
            $outcome.unspentAttributes += [int]$Offset['unspentAttributes']
            foreach ($name in $Offset.Keys) {
                if ($name -match '^(attributes|focus|skills)\.(.+)$') { $outcome[$Matches[1]][$Matches[2]] = [int]$outcome[$Matches[1]][$Matches[2]] + [int]$Offset[$name] }
            }
        }
        $plan = Get-TbgTargetPlan -Rules $Rules -SkillIndex $skillIndex -Targets $targets -Outcome $outcome
        if (-not $plan) { continue }
        $early = 0
        foreach ($s in $targetSkills) { $early += $weights[$s] * [int]$outcome.focus[$s] }
        $results += [pscustomobject]@{
            levelsAfterCreation = $plan.levels
            pointsNeeded = $plan.spent
            weightedStartingFocus = $early
            route = $route
            nextPick = $route[$picked.Count]
            remainingMenus = @($menus | ForEach-Object { [string]$_.id })
            outcome = $outcome
            plan = $plan
        }
    }

    if ($results.Count -eq 0) { throw 'No route can reach every target. Lower a target or relax a required pick.' }
    return @($results | Sort-Object levelsAfterCreation, pointsNeeded, @{ Expression = 'weightedStartingFocus'; Descending = $true }, @{ Expression = { $_.route -join '>' } } | Select-Object -First $Top)
}

function New-TbgAttachReport {
    param([object]$Rules, [object]$Goal, [object]$Live, [object[]]$Plan)

    $options = @{}
    foreach ($menu in @($Rules.menus)) { foreach ($option in @($menu.options)) { $options[[string]$option.id] = $option } }
    $lines = @("# $($Goal.selectedCandidateId) (attach)", '', "Game $($Rules.gameVersion). Rules were read from the live character creation at menu `$($Live.menuId)`.", '')
    $lines += "Picks already made: $(@($Live.picked | ForEach-Object { $_.optionId }) -join ', ')"
    $lines += ''
    if (@($Plan).Count -gt 0) {
        $best = $Plan[0]
        $lines += "Best remaining route reaches every target **$($best.levelsAfterCreation) levels after creation**."
        $lines += ''
        $lines += '| Pick | Reward |'
        $lines += '|---|---|'
        $made = @($Live.picked).Count
        $menuIds = @($best.remainingMenus)
        for ($i = $made; $i -lt @($best.route).Count; $i++) {
            $id = $best.route[$i]
            $effect = ([string]$options[$id].effectText) -replace '\s*[\r\n]+\s*', '; ' -replace '\|', '/'
            $menuLabel = if (($i - $made) -lt $menuIds.Count) { $menuIds[$i - $made] } else { '?' }
            $lines += "| $($options[$id].text) ($menuLabel) | $effect |"
        }
        $lines += ''
        $lines += '| Target | Level | Final focus | Final attribute |'
        $lines += '|---|---|---|---|'
        foreach ($target in @($Goal.targets)) {
            $attribute = [string]@($Rules.skills | Where-Object { $_.id -eq $target.skill })[0].attributes[0]
            $lines += "| $($target.skill) | $($target.level) | $($best.plan.focus[$target.skill]) | $attribute $($best.plan.attributes[$attribute]) |"
        }
    }
    return ($lines -join "`n") + "`n"
}

function ConvertTo-TbgSortedMap {
    param([hashtable]$Map, [switch]$OmitZero)
    $sorted = [ordered]@{}
    foreach ($key in ($Map.Keys | Sort-Object)) { if (-not $OmitZero -or $Map[$key] -ne 0) { $sorted[$key] = $Map[$key] } }
    return $sorted
}

function New-TbgAnalysisReport {
    param([object]$Rules, [object]$Goal, [object[]]$Best, [object[]]$BestAny)

    $names = @{}
    foreach ($menu in @($Rules.menus)) { foreach ($option in @($menu.options)) { $names[[string]$option.id] = $option } }
    $lines = @("# $($Goal.selectedCandidateId)", '', "Game $($Rules.gameVersion). Every number below was read from the running game.", '')
    $lines += "Best route reaches every target **$($Best[0].levelsAfterCreation) levels after creation**."
    $lines += ''
    $lines += '| Pick | Reward |'
    $lines += '|---|---|'
    foreach ($id in $Best[0].route) {
        $effect = ([string]$names[$id].effectText) -replace '\s*[\r\n]+\s*', '; ' -replace '\|', '/'
        $lines += "| $($names[$id].text) | $effect |"
    }
    $lines += ''
    $lines += '| Target | Level | Final focus | Final attribute |'
    $lines += '|---|---|---|---|'
    foreach ($target in @($Goal.targets)) {
        $attribute = [string]@($Rules.skills | Where-Object { $_.id -eq $target.skill })[0].attributes[0]
        $lines += "| $($target.skill) | $($target.level) | $($Best[0].plan.focus[$target.skill]) | $attribute $($Best[0].plan.attributes[$attribute]) |"
    }
    $lines += ''
    if (@($Goal.require | Where-Object { $_ }).Count -gt 0) {
        $lines += "Required picks: $(@($Goal.require) -join ', '). Without them the best route takes $($BestAny[0].levelsAfterCreation) levels: $($BestAny[0].route -join ' > ')."
    }
    return ($lines -join "`n") + "`n"
}
