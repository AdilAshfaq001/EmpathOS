"""Append-only audit log (design doc v2, sections 3.8, 3.14; collection auditLog).

Clients cannot write to auditLog (Firestore rules). Admins read it. Client
(user) names are never written here: user targets are recorded by ID only.
"""
from .firebase import SERVER_TIMESTAMP, db


def log(
    actor,
    action: str,
    target_type: str,
    target_id: str,
    target_label: str = "",
    reason: str = "",
    evidence_path: str = "",
    extra: dict | None = None,
) -> None:
    db().collection("auditLog").add(
        {
            "actorId": actor.uid,
            "actorRole": actor.role,
            "actorName": actor.name,
            "action": action,
            "targetType": target_type,
            "targetId": target_id,
            "targetLabel": target_label,
            "reason": reason,
            "evidencePath": evidence_path,
            "extra": extra or {},
            "at": SERVER_TIMESTAMP,
        }
    )
