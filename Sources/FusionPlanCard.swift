import SwiftUI

struct FusionPlanCard: View {
    let plan: FusionPlan
    let apply: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Label(L("cad.plan"),systemImage:"cube.transparent").font(.headline)
            ForEach(plan.steps.indices,id:\.self) { i in
                Text(plan.steps[i].summary).monospacedDigit().font(.callout)
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
            Text(L("cad.export")).font(.caption).foregroundStyle(Design.secondary)
            Button(L("cad.apply"),action:apply).buttonStyle(WorkspaceButton(kind:.primary))
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(Design.selection,in:RoundedRectangle(cornerRadius:14))
    }
}
