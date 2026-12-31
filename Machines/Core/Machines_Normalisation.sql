INSERT OR IGNORE INTO Tags (Tag, Vocabulary) VALUES ('CLASS_SGA_NORMALISED_MACHINE', 'ABILITY_CLASS');

INSERT OR IGNORE INTO TypeTags (Type, Tag)
SELECT UnitType, 'CLASS_SGA_NORMALISED_MACHINE'
FROM Units
WHERE TraitType IN ('TRAIT_CIVILIZATION_SGA_MACHINES_UNITS',
                    'TRAIT_CIVILIZATION_SGA_SKYNET_V2_HUNTER_KILLERS')
  AND (Combat > 0 OR RangedCombat > 0 OR Bombard > 0);

INSERT OR IGNORE INTO Requirements (RequirementId, RequirementType) VALUES ('SGA_NORM_OPPONENT', 'REQUIREMENT_OPPONENT_UNIT_TAG_MATCHES');

INSERT OR IGNORE INTO RequirementArguments (RequirementId, Name, Value) VALUES ('SGA_NORM_OPPONENT', 'Tag', 'CLASS_SGA_NORMALISED_MACHINE');

-- Only mirror continuous, directly ability-bound strength properties. Each original ability controls whether its own offset is present.
CREATE TEMP TABLE SGA_Normalisation AS
SELECT m.ModifierId AS SourceId, 'SGA_NORM_' || m.ModifierId AS OffsetId,
       a.Value AS PropertyKey, m.OwnerRequirementSetId AS OwnerSet,
       m.SubjectRequirementSetId AS SubjectSet
FROM Modifiers m JOIN ModifierArguments a ON a.ModifierId = m.ModifierId
WHERE m.ModifierType = 'MODIFIER_UNIT_ADJUST_COMBAT_STRENGTH'
  AND a.Name = 'Key' AND a.Value <> '' AND a.Type = 'ARGTYPE_IDENTITY'
  AND m.RunOnce = 0 AND m.Permanent = 0 AND m.NewOnly = 0 AND m.Repeatable = 0
  AND m.OwnerStackLimit IS NULL AND m.SubjectStackLimit IS NULL
  AND m.ModifierId NOT GLOB 'SGA_NORM_*'
  AND EXISTS (SELECT 1 FROM UnitAbilityModifiers u WHERE u.ModifierId = m.ModifierId)
  AND NOT EXISTS (SELECT 1 FROM Modifiers n WHERE n.ModifierId = 'SGA_NORM_' || m.ModifierId)
  AND NOT EXISTS (SELECT 1 FROM ModifierArguments b WHERE b.ModifierId = m.ModifierId AND b.Name <> 'Key');

-- Nest the original test so even a test any set must pass alongside the tag.
INSERT INTO Requirements (RequirementId, RequirementType)
SELECT OffsetId, 'REQUIREMENT_REQUIREMENTSET_IS_MET' FROM SGA_Normalisation WHERE SubjectSet IS NOT NULL;

INSERT INTO RequirementArguments (RequirementId, Name, Value)
SELECT OffsetId, 'RequirementSetId', SubjectSet FROM SGA_Normalisation WHERE SubjectSet IS NOT NULL;

INSERT INTO RequirementSets (RequirementSetId, RequirementSetType)
SELECT OffsetId, 'REQUIREMENTSET_TEST_ALL' FROM SGA_Normalisation;

INSERT INTO RequirementSetRequirements (RequirementSetId, RequirementId)
SELECT OffsetId, 'SGA_NORM_OPPONENT' FROM SGA_Normalisation
UNION ALL SELECT OffsetId, OffsetId FROM SGA_Normalisation WHERE SubjectSet IS NOT NULL;

INSERT INTO Modifiers (ModifierId, ModifierType, OwnerRequirementSetId, SubjectRequirementSetId)
SELECT OffsetId, 'MODIFIER_UNIT_ADJUST_COMBAT_STRENGTH', OwnerSet, OffsetId FROM SGA_Normalisation;

INSERT INTO ModifierArguments (ModifierId, Name, Value)
SELECT OffsetId, 'Key', 'SGA_NORM_' || PropertyKey FROM SGA_Normalisation;

INSERT INTO ModifierStrings (ModifierId, Context, Text)
SELECT OffsetId, 'Preview', CASE WHEN EXISTS (SELECT 1 FROM Units WHERE UnitType = 'UNIT_SGA_MACHINES_SENTINEL')
  THEN 'LOC_SGA_MACHINES_NORMALISATION' ELSE 'LOC_SKYNET_NORMALISATION' END
FROM SGA_Normalisation;

INSERT INTO UnitAbilityModifiers (UnitAbilityType, ModifierId)
SELECT u.UnitAbilityType, n.OffsetId FROM SGA_Normalisation n
JOIN UnitAbilityModifiers u ON u.ModifierId = n.SourceId;

DROP TABLE SGA_Normalisation;

-- Adaptive warfare uses a combat-context tag. Include late-loading units from other mods.
INSERT OR IGNORE INTO Tags (Tag, Vocabulary) VALUES ('CLASS_SGA_ADAPTIVE_COMBAT', 'ABILITY_CLASS');

INSERT OR IGNORE INTO TypeTags (Type, Tag)
SELECT UnitType, 'CLASS_SGA_ADAPTIVE_COMBAT' FROM Units
WHERE Combat > 0 OR RangedCombat > 0 OR Bombard > 0;
