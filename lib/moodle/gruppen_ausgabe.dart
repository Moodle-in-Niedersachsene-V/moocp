// The one place where group names leave the app towards the AI.
//
// Group names are free text and may be names of learners (E33). Every tool
// that shows a group name passes it through here, so a check of group names
// against the names of the participants (#569) can hook in at one point.

/// A group name as it may be shown to the AI.
String gruppenNameAusgeben(String name) => name;

/// A group with Moodle's internal number: `Name (Nr. 5)`. The free text field
/// "Gruppen-ID" (`idnumber`) is never read or shown.
String gruppeMitNummer(String name, int? id) =>
    id == null ? gruppenNameAusgeben(name) : '${gruppenNameAusgeben(name)} (Nr. $id)';
