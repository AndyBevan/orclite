# Used by eng/lint.ps1. These are command-line scripts, so style rules that target reusable modules are off.
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'                        # scripts print to the console on purpose
        'PSUseShouldProcessForStateChangingFunctions'  # internal helpers, not cmdlets; the real switch is -DryRun
        'PSUseSingularNouns'                           # naming style only
        'PSReviewUnusedParameter'                      # false positives: parameters used inside nested script blocks
        'PSPossibleIncorrectUsageOfRedirectionOperator' # false positive on `git ... 2>$null`
    )
}
