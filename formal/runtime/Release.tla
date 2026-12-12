------------------------- MODULE Release -------------------------
EXTENDS Naturals
\* scripts/release-policy.ts publishCandidate. A deployment is an unconditional remote write.
VARIABLES step, active, published, attempted, verified, deployments
v == <<step,active,published,attempted,verified,deployments>>
Init == /\ step = "frozen" /\ active = "old" /\ published = FALSE
        /\ attempted = FALSE /\ verified = FALSE /\ deployments = 0
Move(s) == /\ step' = s /\ UNCHANGED <<active,published,attempted,verified,deployments>>
Upload == /\ step = "frozen" /\ (Move("uploaded") \/ Move("skipped") \/ Move("blocked") \/ Move("failed"))
Publish == /\ step = "uploaded"
           /\ (Move("failed") \/
              (published' = TRUE /\ step' \in {"release","skipped"}
               /\ UNCHANGED <<active,attempted,verified,deployments>>))
Deploy == /\ step = "release" /\ (Move("inProgress") \/ Move("failed"))
Precheck == /\ step = "inProgress"
            /\ (Move("failed") \/ Move("skipped") \/ (active = "old" /\ Move("ready")))
Activate == /\ step = "ready" /\ attempted' = TRUE /\ deployments' = deployments+1
            /\ step' \in {"verify","inspect"} /\ active' \in {active,"candidate"}
            /\ UNCHANGED <<published,verified>>
Verify == /\ step = "verify" /\ (Move("inspect") \/ (active = "candidate" /\ Move("smoke")))
Smoke == /\ step = "smoke"
         /\ (Move("inspect") \/ (active = "candidate" /\ verified' = TRUE /\ step' = "report"
             /\ UNCHANGED <<published,attempted,deployments,active>>))
Report == /\ step = "report" /\ (Move("success") \/ Move("inspect"))
Inspect ==
  /\ step = "inspect"
  /\ (Move("inspectionFailed") \/
      CASE active = "old" -> Move("notNeeded")
        [] active = "other" -> Move("externalChange")
        [] OTHER -> Move("review"))
Review ==
  /\ step = "review"
  /\ (Move("inspectionFailed") \/
      CASE active = "other" -> Move("externalChange")
        [] OTHER -> (Move("manualRequired") \/ Move("blocked")))
External == /\ step \in {"inProgress","ready","verify","smoke","report","inspect","review"}
            /\ active # "other" /\ active' = "other"
            /\ UNCHANGED <<step,published,attempted,verified,deployments>>
Terminal == step \in {"skipped","failed","success","notNeeded","externalChange","blocked","inspectionFailed","manualRequired"}
Next == Upload \/ Publish \/ Deploy \/ Precheck \/ Activate \/ Verify \/ Inspect \/ Review
        \/ Smoke \/ Report \/ External \/ (Terminal /\ UNCHANGED v)
Spec == Init /\ [][Next]_v /\ WF_v(Next)
PublicationFirst == attempted => published
SingleDeployment == deployments <= 1
SuccessAfterActivation == step = "success" => (attempted /\ published /\ verified)
NoExternalRollbackOverwrite == [][(attempted /\ active = "other") => active' = "other"]_v
Terminates == <>Terminal
=============================================================================
