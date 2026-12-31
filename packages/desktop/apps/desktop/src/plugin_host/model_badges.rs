//! Model-picker annotations plugins publish with `Models:SetBadges`.

use std::collections::{HashMap, HashSet};

use super::{ModelBadgeMap, PluginHost};

/// Header meters and row badges are published and invalidated together on account switches.
#[derive(Default)]
pub(crate) struct ModelBadges {
    pub models: ModelBadgeMap,
    pub meters: HashMap<String, (String, bool, f64)>,
    /// Providers whose model rows also show their meter, as a percentage.
    pub rows: HashSet<String>,
}

impl ModelBadges {
    pub(super) fn is_empty(&self) -> bool {
        self.models.is_empty() && self.meters.is_empty()
    }
}

impl PluginHost {
    /// The provider's most restrictive account-wide limit: label, blocked state and percent used.
    pub fn provider_meter(&self, provider: &str) -> Option<(&str, bool, f64)> {
        self.model_badges.values().filter_map(|(_, badges)| badges.meters.get(provider))
            .max_by(|a, b| a.1.cmp(&b.1).then_with(|| a.2.total_cmp(&b.2)))
            .map(|(label, critical, percent)| (label.as_str(), *critical, *percent))
    }

    /// The provider's meter for its model rows, when the plugin asked for rows as well as headings.
    pub fn row_meter(&self, provider: &str) -> Option<(&str, bool, f64)> {
        self.model_badges.values().filter(|(_, badges)| badges.rows.contains(provider)).find_map(|(_, badges)| badges.meters.get(provider))
            .map(|(label, critical, percent)| (label.as_str(), *critical, *percent))
    }
}
