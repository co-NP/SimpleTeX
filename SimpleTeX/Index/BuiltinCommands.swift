import Foundation

/// Commands that aren't defined in any `.sty`/`.ltx` file (engine primitives), plus a curated
/// completion list with argument templates. `$1` marks where the cursor goes; other `$n` become empty.
nonisolated enum BuiltinCommands {
    static let primitives: Set<String> = Set("""
    above abovedisplayshortskip abovedisplayskip abovewithdelims accent adjdemerits advance afterassignment \
    aftergroup atop atopwithdelims badness baselineskip batchmode begingroup belowdisplayshortskip \
    belowdisplayskip binoppenalty botmark box boxmaxdepth brokenpenalty catcode char chardef cleaders closein \
    closeout clubpenalty copy count countdef cr crcr csname day deadcycles def defaulthyphenchar \
    defaultskewchar delcode delimiter delimiterfactor delimitershortfall dimen dimendef discretionary \
    displayindent displaylimits displaystyle displaywidowpenalty displaywidth divide doublehyphendemerits dp \
    dump edef else emergencystretch end endcsname endgroup endinput endlinechar eqno errhelp errmessage \
    errorcontextlines errorstopmode escapechar everycr everydisplay everyhbox everyjob everymath everypar \
    everyvbox exhyphenpenalty expandafter fam fi finalhyphendemerits firstmark floatingpenalty font fontdimen \
    fontname futurelet gdef global globaldefs halign hangafter hangindent hbadness hbox hfil hfill hfilneg \
    hfuzz hoffset holdinginserts hrule hsize hskip hss ht hyphenation hyphenchar hyphenpenalty if ifcase \
    ifcat ifdim ifeof iffalse ifhbox ifhmode ifinner ifmmode ifnum ifodd iftrue ifvbox ifvmode ifvoid ifx \
    ignorespaces immediate indent input inputlineno insert insertpenalties interlinepenalty jobname kern \
    language lastbox lastkern lastpenalty lastskip lccode leaders left lefthyphenmin leftskip leqno let \
    limits linepenalty lineskip lineskiplimit long looseness lower lowercase mag mark mathaccent mathbin \
    mathchar mathchardef mathchoice mathclose mathcode mathinner mathop mathopen mathord mathpunct mathrel \
    mathsurround maxdeadcycles maxdepth meaning medmuskip message middle mkern month moveleft moveright mskip \
    multiply muskip muskipdef newlinechar noalign noboundary noexpand noindent nolimits nonscript \
    nonstopmode nulldelimiterspace nullfont number omit openin openout or outer output outputpenalty over \
    overfullrule overline overwithdelims pagedepth pagefilllstretch pagefillstretch pagefilstretch pagegoal \
    pageshrink pagestretch pagetotal par parfillskip parindent parshape parskip patterns pausing penalty \
    postdisplaypenalty predisplaypenalty predisplaysize pretolerance prevdepth prevgraf radical raise read \
    relax relpenalty right righthyphenmin rightskip romannumeral scriptfont scriptscriptfont \
    scriptscriptstyle scriptspace scriptstyle scrollmode setbox setlanguage sfcode shipout show showbox \
    showboxbreadth showboxdepth showlists showthe skewchar skip skipdef spacefactor spaceskip span special \
    splitbotmark splitfirstmark splitmaxdepth splittopskip string tabskip textfont textstyle the thickmuskip \
    thinmuskip time toks toksdef tolerance topmark topskip tracingcommands tracinglostchars tracingmacros \
    tracingonline tracingoutput tracingpages tracingparagraphs tracingrestores tracingstats uccode uchyph \
    underline unhbox unhcopy unkern unpenalty unskip unvbox unvcopy uppercase vadjust valign vbadness vbox \
    vcenter vfil vfill vfilneg vfuzz voffset vrule vsize vskip vsplit vss vtop wd widowpenalty write xdef \
    xleaders xspaceskip year \
    beginL beginR botmarks clubpenalties currentgrouplevel currentgrouptype currentifbranch currentiflevel \
    currentiftype detokenize dimexpr displaywidowpenalties endL endR eTeXrevision eTeXversion everyeof \
    firstmarks fontchardp fontcharht fontcharic fontcharwd glueexpr glueshrink glueshrinkorder gluestretch \
    gluestretchorder gluetomu ifcsname ifdefined iffontchar interactionmode interlinepenalties lastlinefit \
    lastnodetype marks muexpr mutoglue numexpr pagediscards parshapedimen parshapeindent parshapelength \
    predisplaydirection protected readline savinghyphcodes savingvdiscards scantokens showgroups showifs \
    showtokens splitbotmarks splitdiscards splitfirstmarks TeXXeTstate topmarks tracingassigns tracinggroups \
    tracingifs tracingnesting tracingscantokens unexpanded unless widowpenalties \
    pdfoutput pdftexversion pdftexrevision pdfstrcmp pdfpagewidth pdfpageheight pdfminorversion pdfcompresslevel \
    pdfobjcompresslevel pdfinfo pdfcatalog pdfliteral pdfobj pdfrefobj pdfannot pdfdest pdfoutline \
    pdfximage pdfrefximage pdfsavepos pdflastxpos pdflastypos pdfprimitive pdfadjustspacing pdfprotrudechars \
    pdfmatch pdfescapestring pdfescapename pdfmdfivesum pdffilesize pdfcreationdate pdfuniformdeviate \
    pdfsetrandomseed pdfelapsedtime pdfresettimer pdfshellescape pdfstartlink pdfendlink pdfpageattr \
    pdfpagesattr pdfpageresources pdfmapfile pdfmapline pdfglyphtounicode pdfgentounicode pdfsuppresswarningpagegroup \
    expanded ifincsname ifpdfprimitive ifpdfabsnum ifpdfabsdim lpcode rpcode efcode quitvmode shellescape \
    strcmp creationdate filesize filemoddate filedump mdfivesum uniformdeviate normaldeviate randomseed \
    XeTeXversion XeTeXrevision XeTeXinterchartoks XeTeXcharclass XeTeXinterchartokenstate Umathcode Umathchar \
    Umathchardef Udelimiter Uradical Umathaccent Ucharcat Uchar directlua luatexversion luaescapestring \
    latelua luafunction luadef \
    autocite autocites Autocite Autocites
    """.split(separator: " ").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty })

    /// Common commands shown first in completion, with argument templates.
    static let completions: [(name: String, template: String)] = """
    section|{$1}
    section*|{$1}
    subsection|{$1}
    subsection*|{$1}
    subsubsection|{$1}
    paragraph|{$1}
    chapter|{$1}
    chapter*|{$1}
    part|{$1}
    label|{$1}
    ref|{$1}
    eqref|{$1}
    pageref|{$1}
    autoref|{$1}
    cref|{$1}
    Cref|{$1}
    cite|{$1}
    citep|{$1}
    citet|{$1}
    footnote|{$1}
    emph|{$1}
    textbf|{$1}
    textit|{$1}
    texttt|{$1}
    textsc|{$1}
    textsf|{$1}
    textrm|{$1}
    underline|{$1}
    url|{$1}
    href|{$1}{$2}
    item|$1
    begin|{$1}
    end|{$1}
    usepackage|{$1}
    documentclass|{$1}
    input|{$1}
    include|{$1}
    includegraphics|{$1}
    caption|{$1}
    centering|$1
    newcommand|{$1}{$2}
    renewcommand|{$1}{$2}
    newenvironment|{$1}{$2}{$3}
    DeclareMathOperator|{$1}{$2}
    title|{$1}
    author|{$1}
    date|{$1}
    maketitle|$1
    tableofcontents|$1
    bibliography|{$1}
    bibliographystyle|{$1}
    printbibliography|$1
    addbibresource|{$1}
    frac|{$1}{$2}
    dfrac|{$1}{$2}
    tfrac|{$1}{$2}
    sqrt|{$1}
    binom|{$1}{$2}
    mathbb|{$1}
    mathcal|{$1}
    mathbf|{$1}
    mathrm|{$1}
    mathit|{$1}
    mathsf|{$1}
    mathfrak|{$1}
    boldsymbol|{$1}
    operatorname|{$1}
    text|{$1}
    hat|{$1}
    bar|{$1}
    tilde|{$1}
    vec|{$1}
    dot|{$1}
    ddot|{$1}
    overline|{$1}
    widehat|{$1}
    widetilde|{$1}
    overbrace|{$1}
    underbrace|{$1}
    left|$1
    right|$1
    sum|$1
    prod|$1
    int|$1
    iint|$1
    oint|$1
    lim|$1
    infty|$1
    partial|$1
    nabla|$1
    cdot|$1
    cdots|$1
    ldots|$1
    dots|$1
    vdots|$1
    ddots|$1
    times|$1
    leq|$1
    geq|$1
    neq|$1
    approx|$1
    equiv|$1
    sim|$1
    subset|$1
    subseteq|$1
    in|$1
    notin|$1
    forall|$1
    exists|$1
    to|$1
    mapsto|$1
    rightarrow|$1
    Rightarrow|$1
    leftarrow|$1
    Leftarrow|$1
    iff|$1
    implies|$1
    alpha|$1
    beta|$1
    gamma|$1
    Gamma|$1
    delta|$1
    Delta|$1
    epsilon|$1
    varepsilon|$1
    zeta|$1
    eta|$1
    theta|$1
    Theta|$1
    vartheta|$1
    iota|$1
    kappa|$1
    lambda|$1
    Lambda|$1
    mu|$1
    nu|$1
    xi|$1
    Xi|$1
    pi|$1
    Pi|$1
    rho|$1
    sigma|$1
    Sigma|$1
    tau|$1
    upsilon|$1
    phi|$1
    Phi|$1
    varphi|$1
    chi|$1
    psi|$1
    Psi|$1
    omega|$1
    Omega|$1
    quad|$1
    qquad|$1
    hspace|{$1}
    vspace|{$1}
    newline|$1
    newpage|$1
    clearpage|$1
    noindent|$1
    hline|$1
    toprule|$1
    midrule|$1
    bottomrule|$1
    multicolumn|{$1}{$2}{$3}
    textwidth|$1
    linewidth|$1
    appendix|$1
    """.split(separator: "\n").compactMap { line in
        let parts = line.trimmingCharacters(in: .whitespaces).split(separator: "|", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    static let environments = [
        "document", "itemize", "enumerate", "description", "equation", "equation*", "align", "align*",
        "gather", "gather*", "multline", "multline*", "split", "cases", "matrix", "pmatrix", "bmatrix",
        "vmatrix", "array", "figure", "figure*", "table", "table*", "tabular", "center", "flushleft",
        "flushright", "abstract", "quote", "quotation", "verbatim", "minipage", "proof", "theorem", "lemma",
        "definition", "frame", "tikzpicture", "thebibliography", "appendices", "subfigure", "lstlisting",
        "minted",
    ]

    /// Environments whose body starts with a list item.
    static let listEnvironments: Set<String> = ["itemize", "enumerate", "description"]
}
