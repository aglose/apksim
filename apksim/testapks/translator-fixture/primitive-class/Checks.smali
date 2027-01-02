# Regenerate from translator-fixture with:
# smali assemble primitive-class -o primitive-class.dex
.class public final Lfixture/Checks;
.super Ljava/lang/Object;

.method public static run()Ljava/lang/String;
    .registers 4

    const-class v0, I
    const/4 v1, 0x2
    const/4 v2, 0x3
    filled-new-array {v1, v2}, [I
    move-result-object v3
    invoke-static {v0, v3}, Ljava/lang/reflect/Array;->newInstance(Ljava/lang/Class;[I)Ljava/lang/Object;
    move-result-object v0

    check-cast v0, [[I
    array-length v3, v0
    if-ne v3, v1, :wrong_shape
    const/4 v1, 0x0
    aget-object v0, v0, v1
    array-length v1, v0
    if-ne v1, v2, :wrong_shape
    const-string v0, ""
    return-object v0

    :wrong_shape
    const-string v0, "unexpected array dimensions"
    return-object v0
.end method
